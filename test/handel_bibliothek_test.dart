// Handel und Bibliothek greifen ineinander (seit 1.22.1): Beim Verkauf
// verlässt das vorgemerkte Exemplar die Bibliothek, der Schritt zurück legt
// es wieder hin; ein Einkauf kommt nur einmal an.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late Directory dir;
  late AppDb db;
  late ScanSession library;
  late TradeStore store;

  setUp(() {
    appLanguage = AppLanguage.de;
    dir = Directory.systemTemp.createTempSync('handel');
    db = AppDb.at('${dir.path}/t.sqlite');
    db.db.execute("INSERT INTO products VALUES (1,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (1,3,10)');
    final cm = CardmarketData(db, ApiClient());
    library = ScanSession(db, cm);
    store = TradeStore(db, cm, library);
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  const bone = CardCandidate(
    game: Game.yugioh,
    name: 'Bone Archfiend',
    setName: 'Magnificent Maestros',
    setCode: 'MAMS-EN077',
    cardmarketId: 1,
  );
  // Seit 1.21.6 gibt es Yu-Gi-Oh-Karten ohne Cardmarket-Produkt.
  const loose = CardCandidate(game: Game.yugioh, name: 'Neue Karte', setName: 'Neues Set', setCode: 'NEUS-DE001');

  List<(String, int)> copies() => [for (final e in library.entries) (e.condition, e.quantity)]..sort((a, b) => a.$1.compareTo(b.$1));

  test('Verkauf: Das vorgemerkte Exemplar verlässt die Bibliothek, zurück auf „vorgemerkt“ liegt es wieder da', () {
    final folder = library.addFolder('Tauschordner')!;
    final ex = library.add(bone, condition: 'EX', folderId: folder.id, buyPrice: 4);
    library.add(bone, quantity: 2);
    store.offer(ex);
    var sale = store.sales.single;
    expect(sale.copyText, 'EX · EN');

    expect(store.setStatus(sale, 'verkauft'), 1);
    expect(copies(), [('NM', 2)]);
    sale = store.sales.single;
    expect(sale.moved.single['condition'], 'EX');
    // Weitere Stationen nehmen nichts mehr heraus.
    expect(store.setStatus(sale, 'verschickt'), 0);
    expect(copies(), [('NM', 2)]);

    // Zurück: genau dieses Exemplar, mit Ordner und Einkaufspreis.
    expect(store.setStatus(store.sales.single, 'vorgemerkt'), 1);
    expect(copies(), [('EX', 1), ('NM', 2)]);
    final back = library.entries.firstWhere((e) => e.condition == 'EX');
    expect((library.folderName(back), back.buyPrice), ('Tauschordner', 4));
    expect(store.sales.single.moved, isEmpty);

    // Noch einmal verkauft: wieder nur dieses eine.
    expect(store.setStatus(store.sales.single, 'verkauft'), 1);
    expect(copies(), [('NM', 2)]);
  });

  test('Vormerken: Dasselbe Exemplar zweimal ergibt einen Eintrag mit zwei Karten, mehr als da ist geht nicht', () {
    final nm = library.add(bone, quantity: 2);
    final ex = library.add(bone, condition: 'EX');
    expect(store.unplanned(nm), 3);
    final first = store.offer(nm);
    expect(store.offer(nm), first);
    expect([for (final s in store.sales) (s.copyText, s.quantity)], [('NM · EN', 2)]);
    // Ein anderes Exemplar derselben Karte bekommt seinen eigenen Eintrag.
    expect(store.offer(ex), isNot(first));
    expect(store.sales.length, 2);
    expect(store.unplanned(nm), 0);
    // Verkauft: Beide Einträge nehmen ihre eigenen Exemplare.
    for (final s in store.sales) {
      store.setStatus(s, 'verkauft');
    }
    expect(library.entries, isEmpty);
  });

  test('Verkauf: Karte ohne Cardmarket-Produkt verlässt die Bibliothek auch', () {
    final e = library.add(loose);
    store.offer(e);
    expect(store.setStatus(store.sales.single, 'verkauft'), 1);
    expect(library.entries, isEmpty);
  });

  test('Einkauf: kommt einmal an, der Schritt zurück nimmt die Karten wieder heraus', () {
    store.planPurchase(bone, quantity: 2, price: 3);
    expect(store.setStatus(store.purchases.single, 'angekommen', toLibrary: true), 2);
    expect((library.entries.single.quantity, library.entries.single.buyPrice), (2, 3));
    expect(store.setStatus(store.purchases.single, 'unterwegs'), 2);
    expect(library.entries, isEmpty);
    expect(store.setStatus(store.purchases.single, 'angekommen', toLibrary: true), 2);
    expect(library.entries.single.quantity, 2);
    // Ohne Übernahme bleibt die Bibliothek, wie sie ist, auch beim Schritt zurück.
    store.planPurchase(loose, quantity: 1);
    final other = store.purchases.firstWhere((p) => p.card.name == 'Neue Karte');
    expect(store.setStatus(other, 'angekommen'), 0);
    expect(store.setStatus(store.purchases.firstWhere((p) => p.card.name == 'Neue Karte'), 'bestellt'), 0);
    expect(library.entries.single.quantity, 2);
  });

  test('Einkaufspreis: Gehen zwei Einträge ineinander auf, bleibt die Summe des Bezahlten gleich', () {
    library.add(bone, buyPrice: 10);
    final e = library.add(bone, quantity: 3, buyPrice: 2);
    expect((e.quantity, e.buyPrice), (4, 4));
    // Kennt nur eine Seite den Preis, gilt er für alle.
    final ex = library.add(bone, condition: 'EX');
    ex.condition = 'NM';
    library.update(ex);
    expect((library.entries.single.quantity, library.entries.single.buyPrice), (5, 4));
  });

  test('Sicherung trägt das Exemplar und das Bewegte mit; unlesbare Einträge bleiben draußen', () {
    store.offer(library.add(bone, condition: 'GD'));
    store.setStatus(store.sales.single, 'verkauft');
    final backup = store.exportBackup();
    final trade = (backup['trades'] as List).single as Map<String, dynamic>;
    expect((trade['copy'] as Map)['condition'], 'GD');
    expect((trade['moved'] as List).length, 1);
    final text = jsonEncode({
      'format': 'tcg-collector-bibliothek',
      'version': 6,
      'entries': [],
      ...backup,
      'trades': [
        trade,
        {'kind': 'verkauf', 'card': {'name': 5}, 'status': 'vorgemerkt'},
      ],
    });
    expect(store.importBackup(text, replace: true).$2, 1, reason: 'nur der lesbare Eintrag zählt');
    final sale = store.sales.single;
    expect((sale.copyText, sale.moved.length), ('GD · EN', 1));
    // Zurück auf „vorgemerkt“ legt die Karte auch nach dem Einlesen wieder hin.
    expect(store.setStatus(sale, 'vorgemerkt'), 1);
    expect(library.entries.single.condition, 'GD');
  });

  test('Stückzahl nach dem Verkauf oder Ankommen: Die Bibliothek zieht mit', () {
    final ex = library.add(bone, condition: 'EX', quantity: 2);
    library.add(bone, quantity: 2);
    store.offer(ex);
    final sale = store.sales.single;
    store.setStatus(sale, 'verkauft');
    expect(copies(), [('EX', 1), ('NM', 2)]);
    // Es waren doch drei: erst das zweite EX, dann ein anderes Exemplar.
    expect(store.setQuantity(sale, 3), 2);
    expect(copies(), [('NM', 1)]);
    // Zurück auf eins: Zwei liegen wieder da, das zuletzt genommene zuerst.
    expect(store.setQuantity(sale, 1), 2);
    expect(copies(), [('EX', 1), ('NM', 2)]);
    expect(store.setStatus(store.sales.single, 'vorgemerkt'), 1);
    expect(copies(), [('EX', 2), ('NM', 2)]);
    // Vorgemerkt bewegt die Stückzahl nichts.
    expect(store.setQuantity(store.sales.single, 4), 0);
    expect(copies(), [('EX', 2), ('NM', 2)]);

    store.planPurchase(bone, quantity: 1, price: 3);
    final buy = store.purchases.single;
    store.setStatus(buy, 'angekommen', toLibrary: true);
    expect(library.entries.fold<int>(0, (n, e) => n + e.quantity), 5);
    expect(store.setQuantity(buy, 3), 2);
    expect(library.entries.fold<int>(0, (n, e) => n + e.quantity), 7);
    expect(store.setQuantity(buy, 2), 1);
    expect(store.setStatus(store.purchases.single, 'bestellt'), 2);
    expect(copies(), [('EX', 2), ('NM', 2)]);
  });

  test('Bibliothek zeigt, in welchen Decks eine Karte steht', () {
    store.createDeck(Game.yugioh, 'Orcust', const [(2, 'Bone Archfiend')]);
    store.createDeck(Game.yugioh, 'Anderes', const [(1, 'Neue Karte')]);
    store.createDeck(Game.magic, 'EDH', const [(1, 'Bone Archfiend')]);
    expect([for (final d in store.decksWith(Game.yugioh, 'bone archfiend')) d.name], ['Orcust']);
    expect(store.decksWith(Game.yugioh, 'Fehlt'), isEmpty);
    // Mit Stückzahl, über alle Bereiche des Decks.
    final orcust = store.decks.firstWhere((d) => d.name == 'Orcust');
    store.addCard(orcust, 'Bone Archfiend', zone: DeckZone.side);
    expect([for (final (d, n) in store.copiesInDecks(Game.yugioh, 'Bone Archfiend')) (d.name, n)], [('Orcust', 3)]);
    expect(store.copiesInDecks(Game.yugioh, 'Fehlt'), isEmpty);
    // Dieselbe Zeile im Kartenblatt der Bibliothek und am Verkauf im Handel.
    expect(store.inDecksLine(Game.yugioh, 'Bone Archfiend'), 'Im Deck: 3× Orcust');
    expect(store.inDecksLine(Game.yugioh, 'Fehlt'), isNull);
  });

  test('Steht die Karte in mehreren Decks, heißt die Zeile „In Decks“', () {
    store.createDeck(Game.yugioh, 'Orcust', const [(2, 'Bone Archfiend')]);
    store.createDeck(Game.yugioh, 'Zombies', const [(1, 'Bone Archfiend')]);
    // Die Decks in der Folge der Deckliste, das neueste zuerst.
    expect(store.inDecksLine(Game.yugioh, 'Bone Archfiend'), 'In Decks: 1× Zombies, 2× Orcust');
    appLanguage = AppLanguage.en;
    expect(store.inDecksLine(Game.yugioh, 'Bone Archfiend'), 'In decks: 1× Zombies, 2× Orcust');
  });

  test('Bibliothek zeigt, wie viele Exemplare einer Karte zum Verkauf vorgemerkt sind', () {
    final entry = library.add(bone, quantity: 3);
    expect(store.plannedForSale(Game.yugioh, 'Bone Archfiend'), 0);
    store.offer(entry, quantity: 2);
    expect(store.plannedForSale(Game.yugioh, 'bone archfiend'), 2);
    expect(store.plannedForSale(Game.magic, 'Bone Archfiend'), 0);
    expect(store.plannedForSale(Game.yugioh, 'Neue Karte'), 0);
    // Verkauft ist nicht mehr vorgemerkt: Die Karte hat die Bibliothek verlassen.
    store.setStatus(store.sales.single, 'verkauft');
    expect(store.plannedForSale(Game.yugioh, 'Bone Archfiend'), 0);
  });

  test('Entfernt: Die Vormerkung des Exemplars geht mit, die der übrigen bleibt', () {
    final ex = library.add(bone, condition: 'EX');
    final nm = library.add(bone, quantity: 2);
    store.offer(nm, quantity: 2);
    store.offer(ex);
    // Über die Suche vorgemerkt, ohne Exemplar: hängt nicht an der Bibliothek.
    store.addFromSearch(loose, purchase: false);
    expect(store.plannedBeyond([ex]), 1);
    library.remove(ex);
    expect(store.trimPlanned(bone), 1);
    expect([for (final s in store.sales) (s.card.name, s.copyText, s.quantity)]..sort((a, b) => a.$1.compareTo(b.$1)),
        [('Bone Archfiend', 'NM · EN', 2), ('Neue Karte', null, 1)]);
    // Nichts mehr zu kürzen.
    expect(store.trimPlanned(bone), 0);
    expect(store.plannedBeyond([nm]), 2);
    library.remove(nm);
    expect(store.trimPlanned(bone), 2);
    expect([for (final s in store.sales) s.card.name], ['Neue Karte']);
  });

  test('Stückzahl gesenkt: Die Vormerkung schrumpft auf das, was noch da ist', () {
    final nm = library.add(bone, quantity: 3);
    store.offer(nm, quantity: 3);
    library.setQuantity(nm, 2);
    // Zwei liegen noch da und bleiben vorgemerkt.
    expect(store.trimPlanned(bone), 1);
    expect(store.sales.single.quantity, 2);
    // Verkauftes bleibt, wie es ist: Seine Exemplare haben die Bibliothek
    // schon verlassen.
    store.setStatus(store.sales.single, 'verkauft');
    expect(library.entries, isEmpty);
    expect(store.trimPlanned(bone), 0);
    expect((store.sales.single.status, store.sales.single.quantity), ('verkauft', 2));
  });

  test('Entfernen ohne Folgen für den Handel: Es liegt noch genug da, ein Proxy deckt keinen Verkauf', () {
    final nm = library.add(bone, quantity: 2);
    final ex = library.add(bone, condition: 'EX');
    store.offer(nm, quantity: 2);
    // Das Exemplar in EX ist nicht vorgemerkt, zwei bleiben für die Vormerkung.
    expect(store.plannedBeyond([ex]), 0);
    library.remove(ex);
    expect(store.trimPlanned(bone), 0);
    expect(store.sales.single.quantity, 2);
    // Ein Proxy zählt nicht als Exemplar: Geht er, fehlt dem Handel nichts.
    final proxy = library.markProxy(library.add(bone, condition: 'GD'), true);
    expect(store.plannedBeyond([proxy]), 0);
  });

  test('Frei zum Vormerken ist nur, was der Eintrag selbst noch hat', () {
    final nm = library.add(bone, quantity: 5);
    final ex = library.add(bone, condition: 'EX');
    store.offer(nm, quantity: 4);
    // Über die ganze Karte sind zwei frei, im Eintrag NM aber nur eines:
    // Das andere ist das Exemplar in EX.
    expect(store.unplanned(nm), 2);
    expect(store.unplannedOf(nm), 1);
    expect(store.unplannedOf(ex), 1);
    store.offer(nm);
    expect(store.unplannedOf(nm), 0);
    expect(store.unplannedOf(ex), 1);
  });

  test('Mehrere entfernt: Gekürzt wird je Karte einmal, ohne Vormerkung gar nicht', () {
    final nm = library.add(bone, quantity: 2);
    final ex = library.add(bone, condition: 'EX');
    expect(store.trimPlannedOf([nm, ex]), 0, reason: 'nichts vorgemerkt');
    store.offer(nm, quantity: 2);
    store.offer(ex);
    expect(store.plannedBeyond([nm, ex]), 3);
    library.removeAll([nm, ex]);
    expect(store.trimPlannedOf([nm, ex]), 3);
    expect(store.sales, isEmpty);
  });

  test('Stückzahl einer Vormerkung aus der Bibliothek: nicht mehr, als dort liegt', () {
    final nm = library.add(bone, quantity: 3);
    final ex = library.add(bone, condition: 'EX');
    store.offer(ex);
    store.offer(nm);
    final planned = store.sales.firstWhere((s) => s.copyText == 'NM · EN');
    expect(store.plannedLimit(planned), 3, reason: 'vier Exemplare, eines hält die andere Vormerkung');
    // Ohne Grenze: aus der Suche, Einkäufe, und was nicht mehr vorgemerkt ist.
    store.addFromSearch(loose, purchase: false);
    expect(store.plannedLimit(store.sales.firstWhere((s) => s.card.name == 'Neue Karte')), isNull);
    store.planPurchase(bone);
    expect(store.plannedLimit(store.purchases.single), isNull);
    store.setStatus(planned, 'verkauft');
    expect(store.plannedLimit(planned), isNull);
  });

  test('Sicherung: Eine unlesbare Zeile im Handel verhindert sie nicht', () {
    store.offer(library.add(bone));
    db.db.execute(
      "INSERT INTO sales (card_json, quantity, status, created_at, updated_at, kind) VALUES ('{kaputt',1,'vorgemerkt','x','x','verkauf')",
    );
    expect((store.exportBackup()['trades'] as List).length, 1);
    expect(store.sales.length, 1);
  });

  test('Sicherung dazu: Gleiche Exemplare am selben Ort gehen in einem Eintrag auf', () {
    final folder = library.addFolder('Kiste')!;
    library.add(bone, quantity: 2, buyPrice: 2);
    library.add(bone, condition: 'EX', folderId: folder.id);
    library.add(loose);
    final backup = library.exportBackup();
    expect(library.importBackup(backup, replace: false), 3);
    expect(library.entries.length, 3, reason: 'keine doppelten Zeilen');
    expect(
      [for (final e in library.entries) (e.card.name, e.condition, e.quantity, library.folderName(e))]
        ..sort((a, b) => '${a.$1}${a.$2}'.compareTo('${b.$1}${b.$2}')),
      [('Bone Archfiend', 'EX', 2, 'Kiste'), ('Bone Archfiend', 'NM', 4, null), ('Neue Karte', 'NM', 2, null)],
    );
    expect(library.entries.firstWhere((e) => e.quantity == 4).buyPrice, 2);
    // Ersetzen stellt den Stand der Sicherung her.
    expect(library.importBackup(backup, replace: true), 3);
    expect(library.entries.fold<int>(0, (s, e) => s + e.quantity), 4);
  });

  test('Deck: Gehen zwei Zeilen in einer auf, bleiben Commander und Proxy erhalten', () {
    const magic = CardCandidate(game: Game.magic, name: 'Sol Ring', setName: 'Commander 2021', setCode: 'C21', cardmarketId: 9);
    final deck = store.createDeck(Game.magic, 'EDH', const [(1, 'Sol Ring')], format: 'commander');
    store.addCard(deck, 'Sol Ring', version: magic);
    final any = store.lines(deck).firstWhere((l) => l.isAnyVersion);
    store.setCommanders(deck, ['Sol Ring']);
    store.setProxy(any, true);
    store.setLineVersion(store.lines(deck).firstWhere((l) => l.isAnyVersion), magic);
    final line = store.lines(deck).single;
    expect((line.quantity, line.commander, line.proxy), (2, true, true));
  });
}
