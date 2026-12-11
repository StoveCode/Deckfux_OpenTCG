// Sammlung teilen seit 1.23.0: Bilder in der Datei, großes Bild als Link,
// nur ein Spiel oder bestimmte Ordner teilen, Teile derselben Person stehen
// beim Empfänger nebeneinander.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_filter.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/share/share_sheet.dart';
import 'package:tcg_collector/share/share_thumbs.dart';
import 'package:tcg_collector/share/shared_store.dart';

const _boltUrl = 'https://cards.scryfall.io/small/front/a/b/ab.jpg';
const _magicianUrl = 'https://images.ygoprodeck.com/images/cards_small/46986414.jpg';

const _bolt = CardCandidate(
  game: Game.magic,
  name: 'Lightning Bolt',
  germanName: 'Blitzschlag',
  setName: 'Magic 2010',
  setCode: 'M10',
  collectorNumber: '146',
  cardmarketId: 1,
  price: PriceInfo(trend: 1.2, low: 0.8),
  imageUrl: _boltUrl,
);
const _magician = CardCandidate(
  game: Game.yugioh,
  name: 'Dark Magician',
  germanName: 'Dunkler Magier',
  setName: 'Legend of Blue Eyes White Dragon',
  setCode: 'LOB-EN005',
  cardmarketId: 2,
  price: PriceInfo(trend: 18),
  imageUrl: _magicianUrl,
);
const _counterspell = CardCandidate(
  game: Game.magic,
  name: 'Counterspell',
  setName: 'Tempest',
  setCode: 'TMP',
  cardmarketId: 3,
);

/// Ein Kartenbild, wie es im Bildspeicher liegt: JPEG, [width] breit.
List<int> _picture(int width) {
  final image = img.Image(width: width, height: width * 88 ~/ 63);
  img.fill(image, color: img.ColorRgb8(30, 90, 160));
  return img.encodeJpg(image, quality: 80);
}

void main() {
  late AppDb db;
  late ScanSession lib;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('teilen').path}/t.sqlite');
    lib = ScanSession(db, CardmarketData(db, ApiClient()));
    ShareThumbs.forget();
  });

  tearDown(() {
    ShareSheet.deliver = null;
    ShareSheet.thumbs = null;
  });

  group('Webseite', () {
    test('Bild steht in der Datei, das große Bild ist verlinkt', () {
      lib.add(_bolt, quantity: 2);
      lib.add(_magician);
      lib.add(_counterspell);
      final c = SharedCollection.fromLibrary('Stove', lib.entries, now: DateTime(2026, 12, 11));
      final html = c.toHtml(thumbs: {_boltUrl: 'QUJD'});
      // Eingebettet, wo es ein kleines Bild gibt; sonst die Adresse.
      expect(html, contains('<img loading="lazy" alt="" src="data:image/jpeg;base64,QUJD">'));
      expect(html, contains('<img loading="lazy" alt="" src="$_magicianUrl">'));
      // Der Link führt zum großen Bild.
      expect(html, contains('href="https://cards.scryfall.io/large/front/a/b/ab.jpg"'));
      expect(html, contains('href="https://images.ygoprodeck.com/images/cards/46986414.jpg"'));
      // Ohne Bildadresse bleibt der Platzhalter, ohne Link.
      expect('<div class="platzhalter"></div>'.allMatches(html), hasLength(1));
      expect('<a class="bild"'.allMatches(html), hasLength(2));
      // Die Nummer der Karte steht jetzt auch ohne Skript da.
      expect(html, contains('Magic 2010 · M10 · Nr. 146'));
      // Die Daten für Deckfux bleiben ohne Bilder.
      final data = RegExp(r'<script id="deckfux-daten"[^>]*>([\s\S]*?)</script>').firstMatch(html)![1]!;
      expect(data, isNot(contains('QUJD')));
      expect(SharedCollection.parse(html).cards, 4);
    });

    test('Jede Zeile kennt ihre Stelle in den Daten und ihr Spiel', () {
      lib.add(_magician);
      lib.add(_bolt);
      final c = SharedCollection.fromLibrary('Stove', lib.entries);
      final html = c.toHtml();
      for (final (i, e) in c.entries.indexed) {
        expect(html, contains('<div class="karte" data-i="$i" data-g="${e.card.game.name}">'));
      }
      // Nach Namen geordnet, die Nummern zeigen in die Daten.
      final order = RegExp(r'<div class="name">([^<]*)</div>').allMatches(html).map((m) => m[1]).toList();
      expect(order, ['Dark Magician', 'Lightning Bolt']);
    });

    test('Filter nach Spiel ohne Skript, nur bei mehr als einem Spiel', () {
      lib.add(_bolt);
      final one = SharedCollection.fromLibrary('Stove', lib.entries).toHtml();
      expect(one, isNot(contains('class="wahl"')));
      expect(one, isNot(contains('<label class="chip"')));
      lib.add(_magician);
      final two = SharedCollection.fromLibrary('Stove', lib.entries).toHtml();
      expect(two, contains('<input class="wahl" type="radio" name="spiel" id="g-jedes" checked>'));
      expect(two, contains('<input class="wahl" type="radio" name="spiel" id="g-magic">'));
      expect(two, contains('<label class="chip" for="g-yugioh">Yu-Gi-Oh</label>'));
      // Die Auswahlknöpfe stehen vor Kopf und Liste, sonst greift das Stylesheet nicht.
      expect(two.indexOf('id="g-magic"'), lessThan(two.indexOf('<header>')));
      // Der Hinweis für die Vorschau ohne Skript.
      expect(two, contains('<div class="starr">Vorschau ohne Suche.'));
    });

    test('Ein Name mit Platzhalter wird nicht ersetzt', () {
      lib.add(_bolt);
      final html = SharedCollection.fromLibrary('{{DATEN}} {{LISTE}}', lib.entries).toHtml();
      expect(html, contains('<title>Sammlung von {{DATEN}} {{LISTE}}</title>'));
      expect(SharedCollection.parse(html).owner, '{{DATEN}} {{LISTE}}');
    });

    test('Großes Bild: Scryfall und YGOPRODeck, anderes bleibt', () {
      expect(SharedCollection.largeImageUrl(_boltUrl), 'https://cards.scryfall.io/large/front/a/b/ab.jpg');
      expect(SharedCollection.largeImageUrl('$_boltUrl?1562894979'),
          'https://cards.scryfall.io/large/front/a/b/ab.jpg?1562894979');
      expect(SharedCollection.largeImageUrl(_magicianUrl), 'https://images.ygoprodeck.com/images/cards/46986414.jpg');
      expect(SharedCollection.largeImageUrl('https://example.org/small/x.jpg'), 'https://example.org/small/x.jpg');
    });

    test('Ein Teil der Sammlung steht in Seite, Daten und Dateiname', () {
      lib.add(_bolt);
      final c = SharedCollection.fromLibrary('Stove', lib.entries, part: 'Magic · Tausch & Co');
      final html = c.toHtml();
      expect(html, contains('<div class="teil">Magic · Tausch &amp; Co</div>'));
      expect(c.fileName, 'Deckfux-Sammlung-Stove-Magic-Tausch-Co.html');
      expect(SharedCollection.parse(html).part, 'Magic · Tausch & Co');
      // Ohne Teil bleibt alles wie bisher, auch für ältere Dateien.
      final whole = SharedCollection.fromLibrary('Stove', lib.entries);
      expect(whole.toHtml(), isNot(contains('class="teil"')));
      expect(whole.toJson().containsKey('part'), isFalse);
      expect(SharedCollection.parse(whole.toHtml()).part, isNull);
    });
  });

  group('Auswahl', () {
    late LibraryFolder trade;
    late LibraryFolder box;

    setUp(() {
      trade = lib.addFolder('Tausch')!;
      box = lib.addFolder('Kiste 2')!;
      lib.add(_bolt, quantity: 3, folderId: trade.id);
      lib.add(_magician, quantity: 2, folderId: trade.id);
      lib.add(_counterspell, folderId: box.id);
      lib.add(_bolt, quantity: 4);
    });

    List<String> names(ShareChoice c) => [for (final e in c.pick(lib.entries)) '${e.quantity} ${e.card.name}']..sort();

    test('Alles, ein Spiel, bestimmte Ordner', () {
      expect(ShareChoice().pick(lib.entries), hasLength(4));
      expect(ShareChoice().label(lib), isNull);
      expect(names(ShareChoice(game: Game.yugioh)), ['2 Dark Magician']);
      expect(ShareChoice(game: Game.yugioh).label(lib), 'Yu-Gi-Oh');
      expect(names(ShareChoice(folders: {trade.id})), ['2 Dark Magician', '3 Lightning Bolt']);
      expect(ShareChoice(folders: {trade.id}).label(lib), 'Tausch');
      expect(names(ShareChoice(game: Game.magic, folders: {trade.id, box.id})), ['1 Counterspell', '3 Lightning Bolt']);
      // Die Namen folgen der Reihenfolge der Ordner, nicht der des Antippens.
      expect(ShareChoice(game: Game.magic, folders: {trade.id, box.id}).label(lib), 'Magic · Kiste 2, Tausch');
      expect(names(ShareChoice(folders: {LibraryFilter.noFolder})), ['4 Lightning Bolt']);
      expect(ShareChoice(folders: {LibraryFilter.noFolder}).label(lib), 'Ohne Ordner');
    });

    test('Zur Wahl steht nur, wo im gewählten Spiel Karten liegen', () {
      expect(ShareChoice().folderOptions(lib), [
        (LibraryFilter.noFolder, 'Ohne Ordner', 4),
        (box.id, 'Kiste 2', 1),
        (trade.id, 'Tausch', 5),
      ]);
      expect(ShareChoice(game: Game.yugioh).folderOptions(lib), [(trade.id, 'Tausch', 2)]);
    });

    test('Proxys werden nie geteilt und zählen nicht mit', () {
      lib.add(_counterspell, quantity: 5, folderId: trade.id).proxy = true;
      expect(names(ShareChoice(folders: {trade.id})), ['2 Dark Magician', '3 Lightning Bolt']);
      expect(ShareChoice().folderOptions(lib).firstWhere((o) => o.$1 == trade.id).$3, 5);
    });
  });

  test('Zwei Teile derselben Person stehen nebeneinander, derselbe Teil ersetzt sich', () {
    final store = SharedStore(db);
    SharedCollection of(String? part, int quantity) => SharedCollection(
          owner: 'Alex',
          part: part,
          createdAt: DateTime(2026, 12, 11),
          entries: [SharedEntry(card: _magician, quantity: quantity)],
        );
    store.add(of(null, 1));
    store.add(of('Magic', 2));
    store.add(of('Tausch', 3));
    expect(store.all, hasLength(3));
    final again = store.add(of('Magic', 7));
    expect(again.part, 'Magic');
    expect(store.all, hasLength(3));
    expect({for (final c in store.all) c.part: c.cards}, {null: 1, 'Magic': 7, 'Tausch': 3});
    store.add(of(null, 9));
    expect({for (final c in store.all) c.part: c.cards}, {null: 9, 'Magic': 7, 'Tausch': 3});
  });

  group('Kleine Bilder', () {
    late Directory images;

    setUp(() => images = Directory.systemTemp.createTempSync('bilder'));

    test('aus dem Bildspeicher verkleinert, Fehlendes einmal geladen, nicht zu Habendes bleibt weg', () async {
      File('${images.path}/${CardImageStore.fileName(_boltUrl)}').writeAsBytesSync(_picture(146));
      final asked = <String>[];
      final store = CardImageStore.forTest(images, MockClient((request) async {
        asked.add(request.url.toString());
        if (request.url.toString() == _magicianUrl) return http.Response.bytes(_picture(268), 200);
        return http.Response('', 404);
      }));
      const gone = 'https://cards.scryfall.io/small/front/c/d/cd.jpg';
      final steps = <(int, int)>[];
      final thumbs = await ShareThumbs(store: store, ygoSpacing: Duration.zero)
          .build([_boltUrl, _magicianUrl, gone, _boltUrl], onProgress: (done, total) => steps.add((done, total)));
      expect(thumbs!.keys, unorderedEquals([_boltUrl, _magicianUrl]));
      expect(asked, [_magicianUrl, gone], reason: 'was schon da ist, wird nicht geladen');
      for (final t in thumbs.values) {
        final small = img.decodeJpg(base64Decode(t))!;
        expect(small.width, ShareThumbs.width);
        expect(small.height, greaterThan(small.width));
      }
      expect(steps.first, (0, 3));
      expect(steps.last, (3, 3));
      // Beim zweiten Mal ist nichts mehr zu rechnen und nichts zu laden.
      asked.clear();
      final again = await ShareThumbs(store: store, ygoSpacing: Duration.zero).build([_boltUrl, _magicianUrl]);
      expect(again, thumbs);
      expect(asked, isEmpty);
    });

    test('Abbruch: kein Ergebnis', () async {
      File('${images.path}/${CardImageStore.fileName(_boltUrl)}').writeAsBytesSync(_picture(146));
      final store = CardImageStore.forTest(images, MockClient((_) async => http.Response('', 404)));
      expect(await ShareThumbs(store: store).build([_boltUrl], stopped: () => true), isNull);
    });

    test('Eine Datei, die kein Bild ist, bleibt weg', () {
      expect(encodeThumb(utf8.encode('<html>kein Bild</html>')), isNull);
    });
  });

  group('Blatt', () {
    late Directory images;
    String? fileName;
    String? html;

    setUp(() {
      images = Directory.systemTemp.createTempSync('bilder');
      fileName = null;
      html = null;
      ShareSheet.deliver = (name, page) async {
        fileName = name;
        html = page;
      };
      ShareSheet.thumbs = () => ShareThumbs(
            store: CardImageStore.forTest(images, MockClient((_) async => http.Response('', 404))),
            ygoSpacing: Duration.zero,
          );
    });

    Future<void> open(WidgetTester tester, {Game? game, int? folder}) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showShareSheet(context, library: lib, db: db, game: game, folder: folder),
                child: const Text('auf'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
    }

    /// Tippt „Teilen“ und wartet, bis die Seite übergeben ist.
    Future<void> share(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('teilen-los')));
      await tester.tap(find.byKey(const ValueKey('teilen-los')));
      // Dateien und Bilder brauchen echte Zeit, die Oberfläche die des Tests.
      for (var i = 0; i < 200 && html == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('Ein Spiel, keine Ordner: nur Name und Knopf', (tester) async {
      lib.add(_bolt, quantity: 3);
      await open(tester);
      expect(find.text('Sammlung teilen'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byKey(const ValueKey('teilen-alle')), findsNothing);
      expect(find.text('Teilen · 3 Karten'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Stove');
      await share(tester);
      expect(fileName, 'Deckfux-Sammlung-Stove.html');
      expect(SharedCollection.parse(html!).part, isNull);
      expect(db.meta(ShareSheet.ownerKey), 'Stove');
      expect(find.text('Sammlung teilen'), findsNothing, reason: 'das Blatt schließt sich');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Nur Magic aus bestimmten Ordnern', (tester) async {
      final trade = lib.addFolder('Tausch')!;
      final box = lib.addFolder('Kiste 2')!;
      lib.add(_bolt, quantity: 3, folderId: trade.id);
      lib.add(_magician, quantity: 2, folderId: trade.id);
      lib.add(_counterspell, folderId: box.id);
      lib.add(_bolt, quantity: 4);
      db.setMeta(ShareSheet.ownerKey, 'Stove');
      await open(tester);
      expect(find.text('Teilen · 10 Karten'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('teilen-spiel-magic')));
      await tester.pump();
      expect(find.text('Teilen · 8 Karten'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('teilen-ordner-${trade.id}')));
      await tester.pump();
      expect(find.text('Teilen · 3 Karten'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('teilen-ordner-${box.id}')));
      await tester.pump();
      expect(find.text('Teilen · 4 Karten'), findsOneWidget);
      await share(tester);
      final back = SharedCollection.parse(html!);
      expect(back.part, 'Magic · Kiste 2, Tausch');
      expect([for (final e in back.entries) '${e.quantity} ${e.card.name}']..sort(), ['1 Counterspell', '3 Lightning Bolt']);
      expect(fileName, 'Deckfux-Sammlung-Stove-Magic-Kiste-2-Tausch.html');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Beginnt mit dem, was die Bibliothek zeigt; alle Ordner einzeln sind alle Karten', (tester) async {
      final trade = lib.addFolder('Tausch')!;
      lib.add(_bolt, quantity: 3, folderId: trade.id);
      lib.add(_magician, quantity: 2);
      await open(tester, game: Game.magic, folder: trade.id);
      // Magic ist gewählt; dort liegt alles in einem Ordner, also keine Ordnerwahl.
      expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('teilen-spiel-magic'))).selected, isTrue);
      expect(find.byKey(const ValueKey('teilen-alle')), findsNothing);
      expect(find.text('Teilen · 3 Karten'), findsOneWidget);
      // Alle Spiele: zwei Orte, die Wahl erscheint.
      await tester.tap(find.byKey(const ValueKey('teilen-spiel-alle')));
      await tester.pump();
      expect(find.byKey(const ValueKey('teilen-alle')), findsOneWidget);
      expect(find.text('Teilen · 5 Karten'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('teilen-ordner-${trade.id}')));
      await tester.pump();
      expect(find.text('Teilen · 3 Karten'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('teilen-ordner-${LibraryFilter.noFolder}')));
      await tester.pump();
      expect(find.text('Teilen · 5 Karten'), findsOneWidget);
      await share(tester);
      expect(SharedCollection.parse(html!).part, isNull, reason: 'alles gewählt ist die ganze Sammlung');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Nur Proxys: nichts zu teilen', (tester) async {
      lib.add(_bolt).proxy = true;
      await open(tester);
      expect(find.text('Teilen'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('teilen-los'))).onPressed, isNull);
    });
  });
}
