// Deutsche Karten heißen deutsch, englische englisch, und jede Karte zeigt
// beide Namen und ist unter beiden zu finden.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const signet = CardCandidate(
  game: Game.magic,
  name: 'Boros Signet',
  setName: 'Ravnica Remastered',
  setCode: 'RVR',
  collectorNumber: '251',
  cardmarketId: 7001,
);

void main() {
  late AppDb db;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES "
        "('boros petschaft', 'o-signet', 'Boros Signet', 'Boros-Petschaft'), "
        "('gegenzauber', 'o-counter', 'Counterspell', 'Gegenzauber')");
    // Die Namen aus alten Fassungen gelten als bereinigt.
    db.setMeta('namen_bereinigt', '1');
  });

  group('Namen einer Karte', () {
    test('deutsche Karte: deutsch zuerst, englisch dazu', () {
      final de = signet.withPrintedName('Boros-Petschaft');
      expect(de.displayName, 'Boros-Petschaft');
      expect(de.otherName, 'Boros Signet');
    });

    test('englische Karte: englisch zuerst, der deutsche Name aus den Daten dazu', () {
      final en = signet.copyWith(germanName: 'Boros-Petschaft');
      expect(en.displayName, 'Boros Signet');
      expect(en.otherName, 'Boros-Petschaft');
    });

    test('gleicher Name in beiden Sprachen steht nur einmal da', () {
      expect(signet.copyWith(germanName: 'Boros Signet').otherName, isNull);
      expect(signet.withPrintedName('Boros Signet').otherName, isNull);
      expect(signet.otherName, isNull);
    });

    test('die Sprache des Exemplars entscheidet, welcher Name vorn steht', () {
      final card = signet.copyWith(germanName: 'Boros-Petschaft');
      expect(card.named('DE').displayName, 'Boros-Petschaft');
      expect(card.named('DE').otherName, 'Boros Signet');
      expect(card.named('EN').displayName, 'Boros Signet');
      expect(card.named('EN').otherName, 'Boros-Petschaft');
      // Eine deutsch gespeicherte Karte, deren Exemplar auf Englisch gestellt wird.
      expect(card.withPrintedName('Boros-Petschaft').named('EN').displayName, 'Boros Signet');
    });
  });

  group('Bibliothek', () {
    test('älterer deutscher Eintrag ohne deutschen Namen bekommt ihn beim nächsten Scan', () {
      // Eine Karte, deren deutschen Namen die Daten auf dem Gerät nicht kennen.
      const card = CardCandidate(game: Game.magic, name: 'Orzhov Signet', setName: 'Guild Kit', cardmarketId: 7003);
      final lib = ScanSession(db);
      final old = lib.add(card, language: 'DE');
      expect(old.card.printedName, isNull);
      // Derselbe Druck wird gescannt, diesmal bringt der Scan den deutschen Namen mit.
      final again = lib.add(card.withPrintedName('Orzhov-Petschaft'), language: 'DE');
      expect(identical(old, again), isTrue);
      expect(again.quantity, 2);
      expect(again.shown.displayName, 'Orzhov-Petschaft');
      expect(again.shown.otherName, 'Orzhov Signet');
      // Und er steht so auch in der Datenbank.
      expect(ScanSession(db).entries.single.card.printedName, 'Orzhov-Petschaft');
    });

    test('deutsche Karte, deutscher Eintrag: Der Name aus den Daten steht am neuen Eintrag', () {
      final e = ScanSession(db).add(signet, language: 'DE');
      expect(e.card.printedName, 'Boros-Petschaft');
      expect(ScanSession(db).entries.single.card.printedName, 'Boros-Petschaft');
    });

    test('beim Start: deutsches Exemplar ohne Namen bekommt den deutschen Namen aus den Daten', () {
      ScanSession(db).add(signet, language: 'DE');
      // Wie aus einer alten Fassung: Der deutsche Name fehlt im Eintrag.
      db.db.execute("UPDATE library SET card_json = replace(card_json, '\"printedName\":\"Boros-Petschaft\",', '')");
      expect(db.db.select('SELECT card_json FROM library').single['card_json'], isNot(contains('printedName')));
      final lib = ScanSession(db);
      expect(lib.entries.single.card.printedName, 'Boros-Petschaft');
      expect(lib.entries.single.shown.displayName, 'Boros-Petschaft');
    });

    test('englisches Exemplar bleibt englisch und kennt den deutschen Namen als zweiten', () {
      ScanSession(db).add(signet, language: 'EN');
      final e = ScanSession(db).entries.single;
      expect(e.card.printedName, isNull);
      expect(e.shown.displayName, 'Boros Signet');
      expect(e.shown.otherName, 'Boros-Petschaft');
    });

    test('deutsche und englische Exemplare desselben Drucks bleiben getrennte Einträge', () {
      final lib = ScanSession(db);
      lib.add(signet.withPrintedName('Boros-Petschaft'), language: 'DE');
      lib.add(signet, language: 'EN');
      expect(lib.entries, hasLength(2));
      expect({for (final e in lib.entries) e.shown.displayName}, {'Boros-Petschaft', 'Boros Signet'});
    });
  });

  testWidgets('Suche in der Bibliothek findet deutsch und englisch, die Liste zeigt beide Namen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    lib.add(signet.withPrintedName('Boros-Petschaft'), language: 'DE');
    lib.add(
      const CardCandidate(game: Game.magic, name: 'Counterspell', setName: 'Duskmourn Commander', cardmarketId: 7002),
      language: 'EN',
    );
    await tester.pumpWidget(MaterialApp(
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: TradeStore(db, lookup.cardmarket, lib),
      ),
    ));
    await tester.pump();
    // Beide Karten, jede mit beiden Namen.
    expect(find.text('Boros-Petschaft'), findsOneWidget);
    expect(find.text('Boros Signet'), findsOneWidget);
    expect(find.text('Counterspell'), findsOneWidget);
    expect(find.text('Gegenzauber'), findsOneWidget);

    Future<void> search(String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump();
    }

    await search('gegenzau');
    expect(find.text('Counterspell'), findsOneWidget, reason: 'englische Karte über den deutschen Namen');
    expect(find.text('Boros-Petschaft'), findsNothing);
    await search('signet');
    expect(find.text('Boros-Petschaft'), findsOneWidget, reason: 'deutsche Karte über den englischen Namen');
    expect(find.text('Counterspell'), findsNothing);
    await search('BOROS PETSCH');
    expect(find.text('Boros-Petschaft'), findsOneWidget, reason: 'Großschreibung und Bindestrich egal');
    expect(tester.takeException(), isNull);
  });
}
