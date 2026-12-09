import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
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

  const dingirsuName = 'Dingirsu, the Orcust of the Evening Star';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tcg');
    db = AppDb.at('${dir.path}/t.sqlite');
    // Katalog und Preise: Dingirsu in zwei Versionen, Bone Archfiend in einer.
    db.db.execute("INSERT INTO products VALUES (1,3,'Dingirsu, the Orcust of the Evening Star','dingirsu the orcust of the evening star',10,6680,'2020-01-01')");
    db.db.execute("INSERT INTO products VALUES (2,3,'Dingirsu, the Orcust of the Evening Star','dingirsu the orcust of the evening star',10,6680,'2020-01-01')");
    db.db.execute("INSERT INTO products VALUES (3,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (1,3,4.29),(2,3,0.06),(3,3,0.09)');
    final cm = CardmarketData(db, ApiClient());
    library = ScanSession(db, cm);
    store = TradeStore(db, cm, library);
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  CardCandidate bone() => const CardCandidate(
        game: Game.yugioh,
        name: 'Bone Archfiend',
        setName: 'Magnificent Maestros',
        setCode: 'MAMS-EN077',
        cardmarketId: 3,
      );

  /// Dingirsu als Cardmarket-Produkt 1 (teuer) oder 2 (günstig).
  CardCandidate dingirsu(int id) => CardCandidate(
        game: Game.yugioh,
        name: dingirsuName,
        setName: id == 1 ? 'Magnificent Maestros' : 'Duel Overload',
        setCode: id == 1 ? 'MAMS-EN036' : 'DUOV-EN075',
        variant: id == 1 ? 'Ultra Rare' : 'Common',
        cardmarketId: id,
        imageUrl: 'https://images.ygoprodeck.com/images/cards_small/$id.jpg',
      );

  int rows(String table) => db.db.select('SELECT COUNT(*) AS n FROM $table').first['n'] as int;

  test('Günstigster Preis: gemerkt, bis neue Preise eingelesen sind', () {
    final deck = store.createDeck(Game.yugioh, 'Test', [(1, dingirsuName)]);
    expect(store.lines(deck).single.unitPrice, 0.06);
    // Die Abfrage läuft je Karte nur einmal: Ein geänderter Preis ohne neu
    // eingelesene Preisdatei zeigt sich nicht.
    db.db.execute('UPDATE prices SET trend = 0.02 WHERE id_product = 2');
    expect(store.lines(deck).single.unitPrice, 0.06);
    expect(store.cheapest(Game.yugioh, dingirsuName), 0.06);
    // Das Einlesen einer Preisdatei setzt ihren Stempel, danach gilt der neue Preis.
    db.setMeta('cm_prices_${Game.yugioh.cardmarketId}_created', '2026-12-05T03:00:00');
    expect(store.lines(deck).single.unitPrice, 0.02);
    expect(store.cheapest(Game.yugioh, dingirsuName), 0.02);
  });

  test('Deck: Besitz, fehlende Karten und Kosten', () {
    library.add(bone());
    final deck = store.createDeck(
      Game.yugioh,
      'Test',
      [(3, 'bone archfiend'), (2, dingirsuName), (1, 'Unbekannte Karte')],
    );
    final lines = {for (final l in store.lines(deck)) l.name: l};
    expect(lines['Bone Archfiend']!.isAnyVersion, isTrue);
    expect(lines['Bone Archfiend']!.owned, 1);
    expect(lines['Bone Archfiend']!.missing, 2);
    expect(lines[dingirsuName]!.unitPrice, 0.06);
    expect(lines['Unbekannte Karte']!.unitPrice, isNull);
    expect(TradeStore.missingCost(lines.values), closeTo(2 * 0.09 + 2 * 0.06, 1e-9));
    expect(TradeStore.missingBlocks(lines.values).single.split('\n').length, 3);
    store.setLineQuantity(lines['Bone Archfiend']!, 5);
    expect(store.lines(deck).firstWhere((l) => l.name == 'Bone Archfiend').quantity, 5);
    store.setLineQuantity(lines['Unbekannte Karte']!, 0);
    expect(store.lines(deck).length, 2);
  });

  test('Abgleich: festgelegte Version zuerst, beliebige Version teilt sich den Rest', () {
    // Bibliothek: zwei Exemplare der teuren Version, eins der günstigen.
    library.add(dingirsu(1), quantity: 2);
    library.add(dingirsu(2));
    final deck = store.createDeck(Game.yugioh, 'Test', const []);
    store.addCard(deck, dingirsuName, version: dingirsu(1), quantity: 3);
    store.addCard(deck, dingirsuName, quantity: 2);
    final lines = store.lines(deck);
    expect(lines.length, 2);
    final fixed = lines.firstWhere((l) => !l.isAnyVersion);
    final any = lines.firstWhere((l) => l.isAnyVersion);
    // a) Die festgelegte Version nimmt erst genau diese Version.
    expect(fixed.card!.cardmarketId, 1);
    expect(fixed.ownedExact, 2);
    // c) Was ihr fehlt, deckt eine andere Version (seit 1.21.7).
    expect(fixed.ownedOther, 1);
    expect(fixed.ownedOtherUsed, 1);
    expect(fixed.owned, 3);
    expect(fixed.missing, 0);
    expect(fixed.unitPrice, 4.29);
    // b) Drei Exemplare im Besitz, alle braucht die festgelegte Version.
    expect(any.ownedExact, 0);
    expect(any.ownedOther, 0);
    expect(any.owned, 0);
    expect(any.missing, 2);
    expect(any.unitPrice, 0.06);
    expect(TradeStore.value(lines), closeTo(3 * 4.29 + 2 * 0.06, 1e-9));
    expect(TradeStore.missingCost(lines), closeTo(2 * 0.06, 1e-9));
  });

  test('Abgleich: Die festgelegte Version nimmt nur, was sie braucht', () {
    library.add(dingirsu(1), quantity: 3);
    final deck = store.createDeck(Game.yugioh, 'Test', const []);
    store.addCard(deck, dingirsuName, version: dingirsu(1));
    store.addCard(deck, dingirsuName, version: dingirsu(2), quantity: 2);
    store.addCard(deck, dingirsuName, quantity: 4);
    final lines = store.lines(deck);
    final first = lines.firstWhere((l) => l.card?.cardmarketId == 1);
    final second = lines.firstWhere((l) => l.card?.cardmarketId == 2);
    final any = lines.firstWhere((l) => l.isAnyVersion);
    expect(first.ownedExact, 3);
    expect(first.ownedOther, 0);
    // d) Mehr Besitz als nötig ergibt nie eine negative Zahl.
    expect(first.missing, 0);
    expect(second.ownedExact, 0);
    expect(second.ownedOther, 3);
    // Von drei Exemplaren braucht die erste Version eins, die zwei übrigen
    // decken die zweite Version; für die beliebige bleibt nichts.
    expect(second.ownedOtherUsed, 2);
    expect(second.missing, 0);
    expect(any.owned, 0);
    expect(any.missing, 4);
  });

  test('Abgleich: Karten des anderen Spiels zählen nicht', () {
    library.add(const CardCandidate(game: Game.magic, name: 'Bone Archfiend', setName: 'Testset', cardmarketId: 99));
    final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
    expect(store.lines(deck).single.owned, 0);
    expect(store.lines(deck).single.missing, 1);
  });

  test('Karte hinzufügen: gleiche Version zählt hoch, andere Version bekommt eine eigene Zeile', () {
    final deck = store.createDeck(Game.yugioh, 'Test', const []);
    store.addCard(deck, dingirsuName, version: dingirsu(1));
    store.addCard(deck, dingirsuName, version: dingirsu(1), quantity: 2);
    store.addCard(deck, dingirsuName, version: dingirsu(2));
    store.addCard(deck, dingirsuName, imageUrl: 'https://example.org/bild.jpg');
    store.addCard(deck, dingirsuName);
    final lines = store.lines(deck);
    expect(lines.length, 3);
    expect(lines.firstWhere((l) => l.card?.cardmarketId == 1).quantity, 3);
    expect(lines.firstWhere((l) => l.card?.cardmarketId == 2).quantity, 1);
    final any = lines.firstWhere((l) => l.isAnyVersion);
    expect(any.quantity, 2);
    expect(any.imageUrl, 'https://example.org/bild.jpg');
    // Die Version bleibt mit Set, Seltenheit und Bild erhalten.
    final card = lines.firstWhere((l) => l.card?.cardmarketId == 1).card!;
    expect(card.setName, 'Magnificent Maestros');
    expect(card.variant, 'Ultra Rare');
    expect(card.imageUrl, endsWith('/1.jpg'));
    expect(card.price?.value, 4.29);
  });

  test('Karte hinzufügen: Eine Textliste und die Suche führen dieselbe Karte in einer Zeile', () {
    final deck = store.createDeck(Game.yugioh, 'Test', [(2, 'unbekannte karte')]);
    store.addCard(deck, 'Unbekannte Karte');
    expect(store.lines(deck).single.quantity, 3);
  });

  /// Ein Magic-Druck ohne Cardmarket-Produkt. Die Seltenheit fehlt bei
  /// Kartendaten aus Fassungen vor 0.7.0 und kommt mit neuen Daten dazu.
  CardCandidate wall(String number, {String? variant = 'Uncommon'}) => CardCandidate(
        game: Game.magic,
        name: 'Wall of Omens',
        setName: 'Rise of the Eldrazi',
        setCode: 'ROE',
        collectorNumber: number,
        variant: variant,
      );

  test('Version ohne Cardmarket-Produkt: Set und Nummer bilden den Schlüssel', () {
    expect(TradeStore.versionKey(null), '');
    expect(TradeStore.versionKey(dingirsu(1)), 'cm:1');
    expect(TradeStore.versionKey(wall('53')), 'v:Rise of the Eldrazi|53');
    // Der Schlüssel trennt genau die Drucke, die auch der Abgleich mit der Bibliothek trennt.
    expect(TradeStore.versionKey(wall('53', variant: null)), TradeStore.versionKey(wall('53')));
    expect(ScanSession.sameCard(wall('53', variant: null), wall('53')), isTrue);
    expect(TradeStore.versionKey(wall('54')), isNot(TradeStore.versionKey(wall('53'))));
    library.add(wall('53'));
    final deck = store.createDeck(Game.magic, 'Test', const []);
    store.addCard(deck, 'Wall of Omens', version: wall('53'), quantity: 2);
    store.addCard(deck, 'Wall of Omens', version: wall('54'));
    final lines = store.lines(deck);
    expect(lines.length, 2);
    expect(lines.firstWhere((l) => l.card!.collectorNumber == '53').ownedExact, 1);
    expect(lines.firstWhere((l) => l.card!.collectorNumber == '54').ownedExact, 0);
    expect(lines.firstWhere((l) => l.card!.collectorNumber == '54').ownedOther, 1);
  });

  test('Derselbe Druck mit neuer Seltenheit bleibt eine Zeile, der Besitz zählt einmal', () {
    library.add(wall('53'));
    final deck = store.createDeck(Game.magic, 'Test', [(2, 'Wall of Omens')]);
    // Erst kannten die Kartendaten die Seltenheit nicht, nach dem Neuladen schon.
    store.addCard(deck, 'Wall of Omens', version: wall('53', variant: null));
    store.addCard(deck, 'Wall of Omens', version: wall('53'));
    final lines = store.lines(deck);
    expect(lines.length, 2);
    final fixed = lines.firstWhere((l) => !l.isAnyVersion);
    final any = lines.firstWhere((l) => l.isAnyVersion);
    expect(fixed.quantity, 2);
    // Die Zeile zeigt die Angaben der zuletzt gewählten Fassung.
    expect(fixed.card!.variant, 'Uncommon');
    expect(fixed.ownedExact, 1);
    expect(fixed.missing, 1);
    // Das eine Exemplar braucht die festgelegte Version, für den Rest bleibt keins.
    expect(any.owned, 0);
    expect(any.missing, 2);
    expect(TradeStore.missingBlocks(lines).single, '3 Wall of Omens');
    expect(TradeStore.missingBlocks(lines, withSet: true).single.split('\n'), [
      '2 Wall of Omens',
      '1 Wall of Omens (Rise of the Eldrazi)',
    ]);
  });

  test('Abgleich: Zwei Zeilen desselben Drucks teilen sich die Exemplare, nichts zählt doppelt', () {
    library.add(wall('53'));
    final deck = store.createDeck(Game.magic, 'Test', [(1, 'Wall of Omens')]);
    // Zwei Zeilen für einen Druck kann es aus älteren Ständen geben, als die
    // Seltenheit noch zum Schlüssel gehörte.
    for (final (key, variant) in [('v:ROE|53|', null), ('v:ROE|53|Uncommon', 'Uncommon')]) {
      db.db.execute(
        'INSERT INTO deck_entries (deck_id, name, quantity, version_key, card_json) VALUES (?,?,1,?,?)',
        [deck.id, 'Wall of Omens', key, jsonEncode(wall('53', variant: variant).toJson())],
      );
    }
    final lines = store.lines(deck);
    expect(lines.length, 3);
    final fixed = lines.where((l) => !l.isAnyVersion).toList();
    final any = lines.firstWhere((l) => l.isAnyVersion);
    // Das eine Exemplar deckt die erste Zeile, für die zweite bleibt keins.
    expect([for (final l in fixed) l.owned], [1, 0]);
    expect([for (final l in fixed) l.missing], [0, 1]);
    expect([for (final l in fixed) l.ownedOther], [0, 0]);
    expect(any.owned, 0);
    expect(any.missing, 1);
    expect(lines.every((l) => l.owned >= 0 && l.missing <= l.quantity), isTrue);
    expect(TradeStore.missingBlocks(lines).single, '2 Wall of Omens');
  });

  test('Eingefügte Liste: Ein deutscher Yu-Gi-Oh-Name wird zum englischen Namen der Karte', () {
    void card(int id, String name, String german) {
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), '{}']);
      db.db.execute('INSERT INTO ygo_names (name_norm, id, name) VALUES (?,?,?)', [normYgoName(german), id, german]);
    }

    card(46986414, 'Dark Magician', 'Dunkler Magier');
    card(8001, 'Bone Archfiend', 'Knochen-Erzunterweltler');
    // Ein deutscher Name, den zwei Karten tragen, bleibt, wie er getippt wurde.
    card(9001, 'Harpie Lady 1', 'Harpyie');
    card(9002, 'Harpie Lady 2', 'Harpyie');
    library.add(bone());
    final deck = store.createDeck(
      Game.yugioh,
      'Test',
      [(3, 'dunkler magier'), (2, 'Knochen-Erzunterweltler'), (1, 'Dark Magician'), (1, 'Harpyie')],
    );
    final lines = {for (final l in store.lines(deck)) l.name: l};
    expect(lines.keys, unorderedEquals(['Dark Magician', 'Bone Archfiend', 'Harpyie']));
    expect(lines['Dark Magician']!.quantity, 4);
    // Unter dem englischen Namen greifen Besitz und Preis.
    expect(lines['Bone Archfiend']!.owned, 1);
    expect(lines['Bone Archfiend']!.unitPrice, 0.09);
  });

  test('Version festlegen: Eine Zeile mit deutschem Namen bekommt den Namen der Karte', () {
    library.add(dingirsu(1));
    const german = 'Dingirsu, der Orcust des Abendsterns';
    final deck = store.createDeck(Game.yugioh, 'Test', [(2, german)]);
    var line = store.lines(deck).single;
    // Ohne deutsche Daten bleibt der Name, wie er eingefügt wurde: kein Preis, kein Besitz.
    expect(line.name, german);
    expect(line.unitPrice, isNull);
    expect(line.owned, 0);

    store.setLineVersion(line, dingirsu(1), name: dingirsuName);
    line = store.lines(deck).single;
    expect(line.name, dingirsuName);
    expect(line.card!.cardmarketId, 1);
    expect(line.quantity, 2);
    expect(line.ownedExact, 1);
    expect(line.unitPrice, 4.29);

    // Steht die Karte unter ihrem Namen schon im Deck, gehen die Zeilen zusammen.
    store.addCards(deck, [(3, german)]);
    store.addCard(deck, dingirsuName, quantity: 1);
    expect(store.lines(deck).length, 3);
    store.setLineVersion(store.lines(deck).firstWhere((l) => l.name == german), null, name: dingirsuName);
    var lines = store.lines(deck);
    expect(lines.length, 2);
    expect(lines.every((l) => l.name == dingirsuName), isTrue);
    expect(lines.firstWhere((l) => l.isAnyVersion).quantity, 4);

    // Derselbe Name in anderer Schreibweise ändert die Zeile nicht.
    final any = lines.firstWhere((l) => l.isAnyVersion);
    store.setLineVersion(any, null, name: dingirsuName.toUpperCase());
    lines = store.lines(deck);
    expect(lines.firstWhere((l) => l.isAnyVersion).id, any.id);
    expect(lines.every((l) => l.name == dingirsuName), isTrue);
  });

  test('Version festlegen: Zeile wechselt die Version oder geht in einer vorhandenen auf', () {
    final deck = store.createDeck(Game.yugioh, 'Test', [(2, dingirsuName)]);
    store.addCard(deck, dingirsuName, version: dingirsu(1));
    var lines = store.lines(deck);
    expect(lines.length, 2);
    // Die beliebige Version bekommt Version 1: Die gibt es schon, beide gehen zusammen.
    store.setLineVersion(lines.firstWhere((l) => l.isAnyVersion), dingirsu(1));
    lines = store.lines(deck);
    expect(lines.single.card!.cardmarketId, 1);
    expect(lines.single.quantity, 3);
    // Ohne Zwilling wechselt die Zeile an Ort und Stelle.
    final id = lines.single.id;
    store.setLineVersion(lines.single, dingirsu(2));
    lines = store.lines(deck);
    expect(lines.single.id, id);
    expect(lines.single.card!.cardmarketId, 2);
    expect(lines.single.unitPrice, 0.06);
    // Zurück auf beliebig: Das Bild der Version bleibt als Vorschau.
    store.setLineVersion(lines.single, null);
    lines = store.lines(deck);
    expect(lines.single.isAnyVersion, isTrue);
    expect(lines.single.quantity, 3);
    expect(lines.single.imageUrl, endsWith('/2.jpg'));
    expect(rows('deck_entries'), 1);
  });

  test('Version festlegen: Eine festgelegte Version geht in der beliebigen auf', () {
    final deck = store.createDeck(Game.yugioh, 'Test', [(2, dingirsuName)]);
    store.addCard(deck, dingirsuName, version: dingirsu(1), quantity: 2);
    store.setLineVersion(store.lines(deck).firstWhere((l) => !l.isAnyVersion), null);
    final line = store.lines(deck).single;
    expect(line.isAnyVersion, isTrue);
    expect(line.quantity, 4);
    expect(line.imageUrl, endsWith('/1.jpg'));
  });

  test('Alte Decks ziehen beim Öffnen der Datenbank in die neue Tabelle um', () {
    final deck = store.createDeck(Game.yugioh, 'Alt', const []);
    // So lagen Decks vor 0.7.0: nur Name und Anzahl.
    db.db.execute('INSERT INTO deck_cards (deck_id, name, quantity) VALUES (?,?,?), (?,?,?)',
        [deck.id, 'Bone Archfiend', 3, deck.id, dingirsuName, 1]);
    expect(store.lines(deck), isEmpty);
    db.db.close();

    final again = AppDb.at('${dir.path}/t.sqlite');
    final cm = CardmarketData(again, ApiClient());
    final lib = ScanSession(again, cm)..add(bone());
    final reopened = TradeStore(again, cm, lib);
    final lines = {for (final l in reopened.lines(reopened.decks.single)) l.name: l};
    expect(lines.keys, unorderedEquals(['Bone Archfiend', dingirsuName]));
    expect(lines['Bone Archfiend']!.quantity, 3);
    expect(lines['Bone Archfiend']!.isAnyVersion, isTrue);
    expect(lines['Bone Archfiend']!.missing, 2);
    expect(again.db.select('SELECT COUNT(*) AS n FROM deck_cards').first['n'], 0);
    // Ein zweites Öffnen verdoppelt nichts.
    again.db.close();
    final third = AppDb.at('${dir.path}/t.sqlite');
    expect(third.db.select('SELECT COUNT(*) AS n FROM deck_entries').first['n'], 2);
    db = third;
  });

  test('Deckliste und fehlende Karten als Text, mit und ohne Set', () {
    library.add(dingirsu(1));
    final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'Bone Archfiend')]);
    store.addCard(deck, dingirsuName, version: dingirsu(1), quantity: 2);
    store.addCard(deck, dingirsuName, version: dingirsu(2));
    store.addCard(deck, dingirsuName);
    final lines = store.lines(deck);
    expect(TradeStore.deckText(lines).split('\n'), ['3 Bone Archfiend', '4 $dingirsuName']);
    expect(TradeStore.deckText(lines, withSet: true).split('\n'), [
      '3 Bone Archfiend',
      '1 $dingirsuName',
      '2 $dingirsuName (Magnificent Maestros)',
      '1 $dingirsuName (Duel Overload)',
    ]);
    // Besitz: ein Exemplar der Version 1. Es fehlen eins von Version 1, eins
    // von Version 2 und das Exemplar in beliebiger Version.
    expect(TradeStore.missingBlocks(lines).single.split('\n'), ['3 Bone Archfiend', '3 $dingirsuName']);
    expect(TradeStore.missingBlocks(lines, withSet: true).single.split('\n'), [
      '3 Bone Archfiend',
      '1 $dingirsuName',
      '1 $dingirsuName (Magnificent Maestros)',
      '1 $dingirsuName (Duel Overload)',
    ]);
  });

  test('Fehlende Karten in Blöcken zu 150', () {
    final lines = [for (var i = 0; i < 320; i++) DeckLine(id: i, name: 'Karte $i', quantity: 1)];
    final blocks = TradeStore.missingBlocks(lines);
    expect(blocks.length, 3);
    expect(blocks.first.split('\n').length, 150);
    expect(blocks.last.split('\n').length, 20);
    expect(TradeStore.missingBlocks(lines, size: 400).length, 1);
    expect(TradeStore.missingBlocks(const [DeckLine(id: 1, name: 'Karte', quantity: 2, owned: 2)]), isEmpty);
  });

  test('Deck umbenennen und löschen: Die Zeilen verschwinden mit', () {
    final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'Bone Archfiend')]);
    final other = store.createDeck(Game.yugioh, 'Bleibt', [(1, 'Bone Archfiend')]);
    store.addCard(deck, dingirsuName, version: dingirsu(1));
    store.renameDeck(deck, 'Neuer Name');
    expect(store.decks.map((d) => d.name), contains('Neuer Name'));
    expect(rows('deck_entries'), 3);
    store.deleteDeck(deck);
    expect(store.decks.single.id, other.id);
    expect(rows('deck_entries'), 1);
    expect(store.lines(other).single.quantity, 1);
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

  group('Einkauf', () {
    const anyVersion = CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: '');

    test('vormerken: dieselbe Karte nicht doppelt, die größere Stückzahl gilt', () {
      store.planPurchase(bone(), quantity: 2);
      store.planPurchase(bone(), quantity: 1);
      expect(store.purchases.single.quantity, 2);
      store.planPurchase(bone(), quantity: 3);
      expect(store.purchases.single.quantity, 3);
      // Ohne festgelegte Version ist es ein eigener Eintrag.
      store.planPurchase(anyVersion, quantity: 1);
      store.planPurchase(anyVersion, quantity: 1);
      expect(store.purchases, hasLength(2));
      expect(store.purchases.every((p) => p.isPurchase && p.status == 'vorgemerkt'), isTrue);
      // Der Preisvorschlag ist der Trend der Version.
      expect(store.purchases.firstWhere(TradeStore.hasVersion).price, 0.09);
    });

    test('Einkäufe und Verkäufe stehen in getrennten Listen', () {
      final entry = library.add(bone());
      store.offer(entry);
      store.planPurchase(bone(), quantity: 2);
      expect(store.sales, hasLength(1));
      expect(store.sales.single.isPurchase, isFalse);
      expect(store.purchases, hasLength(1));
    });

    test('angekommen: auf Wunsch in die Bibliothek, mit dem Preis als Einkaufspreis', () {
      store.planPurchase(bone(), quantity: 2, price: 0.5);
      final p = store.purchases.single;
      store.setStatus(p, 'bestellt');
      store.setStatus(p, 'unterwegs');
      expect(library.count, 0);
      store.setStatus(p, 'angekommen', toLibrary: true);
      expect(library.count, 2);
      expect(library.entries.single.buyPrice, 0.5);
      expect(store.purchases.single.status, 'angekommen');
      // Ein zweites Mal "angekommen" legt nichts doppelt an.
      store.setStatus(store.purchases.single, 'angekommen', toLibrary: true);
      expect(library.count, 2);
    });

    test('angekommen ohne Übernahme: Die Bibliothek bleibt, wie sie ist', () {
      store.planPurchase(bone(), quantity: 2);
      store.setStatus(store.purchases.single, 'angekommen');
      expect(library.count, 0);
    });

    test('ohne festgelegte Version geht nichts in die Bibliothek', () {
      store.planPurchase(anyVersion, quantity: 1);
      expect(TradeStore.hasVersion(store.purchases.single), isFalse);
      store.setStatus(store.purchases.single, 'angekommen', toLibrary: true);
      expect(library.count, 0);
      expect(store.purchases.single.status, 'angekommen');
    });

    test('ein Einkauf nimmt nichts aus der Bibliothek', () {
      library.add(bone(), quantity: 3);
      store.planPurchase(bone(), quantity: 1);
      store.setStatus(store.purchases.single, 'bestellt');
      expect(library.count, 3);
    });
  });

  group('Sicherung', () {
    (AppDb, ScanSession, TradeStore) fresh() {
      final other = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
      final cm = CardmarketData(other, ApiClient());
      final lib = ScanSession(other, cm);
      return (other, lib, TradeStore(other, cm, lib));
    }

    String backup() {
      final deck = store.createDeck(Game.yugioh, 'Drachen', [(2, 'Unbekannte Karte')]);
      store.addCard(deck, 'Bone Archfiend', version: bone(), quantity: 3);
      final entry = library.add(bone(), quantity: 2);
      store.offer(entry);
      store.planPurchase(bone(), quantity: 1, price: 0.5);
      store.setStatus(store.purchases.single, 'bestellt');
      return library.exportBackup(extra: store.exportBackup());
    }

    test('Decks und Handel reisen mit der Bibliothek', () {
      final text = backup();
      final (_, lib2, store2) = fresh();
      expect(lib2.importBackup(text, replace: true), 1);
      expect(store2.importBackup(text, replace: true), (1, 2));
      final deck = store2.decks.single;
      expect((deck.name, deck.game), ('Drachen', Game.yugioh));
      final lines = store2.lines(deck);
      expect({for (final l in lines) '${l.quantity} ${l.name} ${l.isAnyVersion ? 'beliebig' : l.card!.setCode}'},
          {'2 Unbekannte Karte beliebig', '3 Bone Archfiend MAMS-EN077'});
      expect(store2.sales.single.status, 'vorgemerkt');
      expect(store2.purchases.single.status, 'bestellt');
      expect(store2.purchases.single.price, 0.5);
    });

    test('dazu statt ersetzen: Vorhandenes bleibt', () {
      final text = backup();
      expect(store.importBackup(text, replace: false), (1, 2));
      expect(store.decks, hasLength(2));
      expect(store.sales, hasLength(2));
      expect(store.purchases, hasLength(2));
      expect(store.importBackup(text, replace: true), (1, 2));
      expect(store.decks, hasLength(1));
      expect(store.sales.length + store.purchases.length, 2);
    });

    test('eine alte Sicherung ohne Decks lässt Decks und Handel unberührt', () {
      backup();
      const old = '{"format":"tcg-collector-bibliothek","version":2,"entries":[]}';
      expect(store.importBackup(old, replace: true), (0, 0));
      expect(store.decks, hasLength(1));
      expect(store.sales, hasLength(1));
    });
  });

  test('Proxys: getrennt von den Wants, mit Preis gespart, in der Sicherung', () {
    final deck = store.createDeck(Game.magic, 'Proxy', const [(4, 'Lightning Bolt'), (2, 'Counterspell')]);
    var lines = store.lines(deck);
    final bolt = lines.firstWhere((l) => l.name == 'Lightning Bolt');
    store.setProxy(bolt, true);
    lines = store.lines(deck);
    final proxied = lines.firstWhere((l) => l.name == 'Lightning Bolt');
    expect(proxied.proxy, isTrue);
    expect(proxied.toBuy, 0);
    expect(proxied.proxies, proxied.missing);
    // Wants: nur was gekauft werden soll; Proxys als eigene Liste.
    expect(TradeStore.missingBlocks(lines).single, isNot(contains('Lightning Bolt')));
    expect(TradeStore.proxyText(lines), '${proxied.missing} Lightning Bolt');
    // Die Sicherung trägt den Haken mit.
    final backup = store.exportBackup();
    final entry = ((backup['decks'] as List).first['entries'] as List).firstWhere((e) => e['name'] == 'Lightning Bolt');
    expect(entry['proxy'], isTrue);
  });

  test('Commander: wird markiert, steht vorn, fehlt er, kommt er ins Deck; die Sicherung trägt ihn mit', () {
    final d = store.createDeck(Game.magic, 'Krenko', const [(1, 'Sol Ring'), (30, 'Mountain')], format: 'commander');
    store.setCommanders(d, ['Krenko, Mob Boss'], images: {'Krenko, Mob Boss': 'https://img/krenko.jpg'});
    var lines = store.lines(d);
    expect(lines.first.name, 'Krenko, Mob Boss');
    expect(lines.first.commander, isTrue);
    expect(lines.first.quantity, 1);
    expect(lines.first.imageUrl, 'https://img/krenko.jpg');
    expect(lines.where((l) => l.commander), hasLength(1));
    // Partner: zwei; ein neuer Satz ersetzt den alten.
    store.setCommanders(d, ['Sol Ring', 'Krenko, Mob Boss']);
    lines = store.lines(d);
    expect([for (final l in lines) if (l.commander) l.name], ['Krenko, Mob Boss', 'Sol Ring']);
    expect(lines.firstWhere((l) => l.name == 'Sol Ring').quantity, 1, reason: 'keine zweite Zeile');
    final entries = (store.exportBackup()['decks'] as List).first['entries'] as List;
    expect(entries.where((e) => e['commander'] == true), hasLength(2));
  });
}
