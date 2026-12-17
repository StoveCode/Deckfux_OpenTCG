// Proxys in der Bibliothek (seit 1.22.0): für den Verkauf gesperrt, ohne
// Wert, im Deck als vorhanden (Proxy).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/sell_suggestions.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late Directory dir;
  late AppDb db;
  late ScanSession library;
  late TradeStore store;

  setUp(() {
    appLanguage = AppLanguage.de;
    dir = Directory.systemTemp.createTempSync('proxy');
    db = AppDb.at('${dir.path}/t.sqlite');
    db.db.execute("INSERT INTO products VALUES (1,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
    db.db.execute("INSERT INTO products VALUES (2,3,'Ash Blossom','ash blossom',11,6680,'2020-01-01')");
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (1,3,10),(2,3,20)');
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
        cardmarketId: 1,
      );

  CardCandidate ash() => const CardCandidate(
        game: Game.yugioh,
        name: 'Ash Blossom',
        setName: 'Maximum Gold',
        setCode: 'MAGO-EN021',
        cardmarketId: 2,
      );

  test('Proxy zählt nicht zum Wert und bleibt nach dem Neuladen Proxy', () {
    final e = library.add(bone(), quantity: 2);
    library.add(ash());
    expect(library.total, 40);
    final target = library.markProxy(e, true);
    expect(identical(target, e), isTrue);
    expect(e.proxy, isTrue);
    expect(e.worth, 0);
    // Der Trend der Karte bleibt sichtbar, der Wert der Sammlung sinkt.
    expect(e.unitValue, 10);
    expect(library.total, 20);
    expect(library.count, 3);
    expect(library.withoutPrice, 0);
    final again = ScanSession(db, CardmarketData(db, ApiClient()));
    final reread = again.entries.firstWhere((x) => x.card.cardmarketId == 1);
    expect(reread.proxy, isTrue);
    expect(again.total, 20);
  });

  test('Teil eines Eintrags wird Proxy, eine neue Karte kommt nicht zu den Proxys', () {
    final e = library.add(bone(), quantity: 3);
    final proxies = library.markProxy(e, true, count: 2);
    expect(proxies.proxy, isTrue);
    expect(proxies.quantity, 2);
    expect(e.proxy, isFalse);
    expect(e.quantity, 1);
    expect(library.total, 10);
    // Scan oder Einkauf: Die Karte ist echt.
    final scanned = library.add(bone());
    expect(identical(scanned, e), isTrue);
    expect(e.quantity, 2);
    expect(proxies.quantity, 2);
    // Zurück auf echt: Die Exemplare gehen im echten Eintrag auf.
    final back = library.markProxy(proxies, false);
    expect(identical(back, e), isTrue);
    expect(e.quantity, 4);
    expect(library.entries.length, 1);
    expect(library.total, 40);
  });

  test('Verkauf: kein Vorschlag für Proxys, verkaufte Karte nimmt kein Proxy-Exemplar', () {
    final real = library.add(bone());
    final proxy = library.markProxy(library.add(ash(), quantity: 2), true);
    final suggestions = suggestSales(entries: library.entries, min: 1, nameKey: TradeStore.nameKey);
    expect([for (final s in suggestions.free) s.entry], [real]);
    // Ein echtes und ein Proxy-Exemplar derselben Version.
    library.markProxy(real, true);
    final bones = library.add(bone());
    expect(library.entries.where((e) => e.card.cardmarketId == 1).length, 2);
    store.offer(bones);
    store.setStatus(store.sales.single, 'verkauft');
    final left = library.entries.where((e) => e.card.cardmarketId == 1).toList();
    expect(left.length, 1);
    expect(left.single.proxy, isTrue);
    expect(proxy.quantity, 2);
  });

  test('Deck: Proxy aus der Bibliothek zählt als vorhanden, echte Karten zuerst', () {
    library.add(bone());
    library.markProxy(library.add(bone(), folderId: null, condition: 'EX'), true);
    final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'Bone Archfiend')]);
    var line = store.lines(deck).single;
    expect(line.owned, 2);
    expect(line.ownedProxy, 1);
    expect(line.missing, 1);
    expect(line.toBuy, 1);
    expect(deckOwnedText(line), '2 von 3 da · 1 Proxy · 1 fehlt');
    // Braucht das Deck nur eine, deckt sie die echte Karte.
    store.setLineQuantity(line, 1);
    line = store.lines(deck).single;
    expect(line.ownedProxy, 0);
    expect(deckOwnedText(line), 'da');
    // Festgelegte Version: erst die echte, dann der Proxy.
    final fixed = store.createDeck(Game.yugioh, 'Fest', const []);
    store.addCard(fixed, 'Bone Archfiend', version: bone(), quantity: 2);
    line = store.lines(fixed).single;
    expect(line.owned, 2);
    expect(line.ownedProxy, 1);
    expect(line.missing, 0);
    expect(deckOwnedText(line), 'alle 2 da · 1 Proxy');
  });

  group('Deck und Bibliothek greifen ineinander (seit 1.22.1)', () {
    DeckLine only(Deck deck) => store.lines(deck).single;

    test('Im Deck markiert: Die Zeile nimmt den Proxy der Bibliothek, die echte Karte bleibt frei', () {
      final real = library.add(bone());
      final proxy = library.markProxy(library.add(bone(), condition: 'EX'), true);
      final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
      expect(only(deck).asProxy, isFalse);
      expect(only(deck).used.single.$1, real);
      // Verkaufsvorschlag: Die echte Karte steckt im Deck.
      expect(store.sellSuggestions(min: 1).free, isEmpty);

      final change = store.proxyOn(deck, only(deck));
      expect((change.marked, change.ask.length), (0, 0));
      expect(only(deck).asProxy, isTrue);
      expect(only(deck).used.single.$1, proxy);
      expect(deckOwnedText(only(deck)), 'da · Proxy');
      // Die Bibliothek bleibt, wie sie ist; die echte Karte ist jetzt frei.
      expect((real.proxy, proxy.proxy), (false, true));
      expect([for (final s in store.sellSuggestions(min: 1).free) s.entry], [real]);

      // Ausschalten: wieder die echte Karte, der Proxy bleibt ein Proxy.
      expect(store.proxyOff(deck, only(deck)), 0);
      expect(only(deck).asProxy, isFalse);
      expect((real.proxy, proxy.proxy), (false, true));
    });

    test('Im Deck markiert: Das vorhandene Exemplar wird in der Bibliothek zum Proxy und zurück', () {
      final e = library.add(bone());
      final deck = store.createDeck(Game.yugioh, 'Fest', const []);
      store.addCard(deck, 'Bone Archfiend', version: bone());
      expect(ScanSession.valueOf(library.entries), 10);

      expect(store.proxyOn(deck, only(deck)).marked, 1);
      expect(e.proxy, isTrue);
      expect(ScanSession.valueOf(library.entries), 0);
      expect(only(deck).asProxy, isTrue);
      expect(deckOwnedText(only(deck)), 'da · Proxy');

      expect(store.proxyOff(deck, only(deck)), 1);
      expect(library.entries.single.proxy, isFalse);
      expect(only(deck).asProxy, isFalse);
      expect(ScanSession.valueOf(library.entries), 10);
    });

    test('In der Bibliothek markiert: Der Schalter im Deck steht ohne Zutun auf Proxy', () {
      final e = library.add(bone());
      final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
      library.markProxy(e, true);
      expect(only(deck).proxy, isFalse);
      expect(only(deck).asProxy, isTrue);
      // Im Deck ausgeschaltet, ist die Karte auch in der Bibliothek wieder echt.
      expect(store.proxyOff(deck, only(deck)), 1);
      expect(library.entries.single.proxy, isFalse);
    });

    test('Im Deck zum Proxy gemacht: Die Vormerkung des Exemplars fällt weg, wenn das Blatt schließt', () {
      final e = library.add(bone());
      store.offer(e);
      final deck = store.createDeck(Game.yugioh, 'Fest', const []);
      store.addCard(deck, 'Bone Archfiend', version: bone());
      expect(store.proxyOn(deck, only(deck)).marked, 1);
      // Nicht schon beim Umschalten: Das Deck kürzt, wenn das Blatt der Zeile
      // schließt oder man das Deck verlässt.
      expect(store.sales, hasLength(1));
      store.trimPlannedOf(library.entries);
      expect(store.sales, isEmpty);
    });

    test('Im Deck zum Proxy gemacht und gleich wieder echt: Die Vormerkung bleibt mit Preis, Käufer und Notiz', () {
      final e = library.add(bone());
      final id = store.offer(e);
      store.updateSale(store.sales.single
        ..price = 12
        ..buyer = 'Anna'
        ..note = 'Freitag beim Turnier');
      final deck = store.createDeck(Game.yugioh, 'Fest', const []);
      store.addCard(deck, 'Bone Archfiend', version: bone());
      expect(store.proxyOn(deck, only(deck)).marked, 1);
      expect(store.proxyOff(deck, only(deck)), 1);
      store.trimPlannedOf(library.entries);
      final sale = store.sales.single;
      expect(
        (sale.id, sale.quantity, sale.price, sale.buyer, sale.note, sale.status),
        (id, 1, 12.0, 'Anna', 'Freitag beim Turnier', 'vorgemerkt'),
      );
    });

    test('Mehrere Exemplare zu Proxys gemacht: Die Vormerkung behält nur die echten', () {
      final e = library.add(bone(), quantity: 3);
      store.offer(e, quantity: 3);
      final deck = store.createDeck(Game.yugioh, 'Test', [(2, 'Bone Archfiend')]);
      expect(store.markProxies(store.proxyOn(deck, only(deck)).ask), 2);
      // Gekürzt wird erst beim Schließen des Blatts.
      expect(store.sales.single.quantity, 3);
      store.trimPlannedOf(library.entries);
      expect(store.sales.single.quantity, 1);
    });

    test('Mehrere Exemplare: Die App fragt, statt zu raten', () {
      final e = library.add(bone(), quantity: 3);
      final deck = store.createDeck(Game.yugioh, 'Test', [(2, 'Bone Archfiend')]);
      final ask = store.proxyOn(deck, only(deck)).ask;
      expect(ask, [(e, 2)]);
      expect(e.proxy, isFalse);
      expect(store.markProxies(ask), 2);
      expect([for (final x in library.entries) (x.quantity, x.proxy)], unorderedEquals([(1, false), (2, true)]));
      expect(only(deck).ownedProxy, 2);
      expect(deckOwnedText(only(deck)), 'alle 2 da · 2 Proxys');
    });

    test('Zwei Einträge derselben Karte: Auswahl mit Vorschlag, Abbrechen ändert nichts', () {
      final nm = library.add(bone());
      final ex = library.add(bone(), condition: 'EX');
      final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
      final line = only(deck);
      final ask = store.proxyOn(deck, line).ask;
      expect(ask.map((a) => a.$1).toSet(), {nm, ex});
      expect(ask.fold<int>(0, (s, a) => s + a.$2), 1);
      // Abgebrochen.
      store.setProxy(line, line.proxy);
      expect(only(deck).proxy, isFalse);
      expect(library.entries.any((x) => x.proxy), isFalse);
    });

    test('Fehlt die Karte, merkt sich nur das Deck den Proxy', () {
      final e = library.add(bone());
      final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'Bone Archfiend')]);
      final change = store.proxyOn(deck, only(deck));
      expect((change.marked, change.ask.length), (0, 0));
      expect(e.proxy, isFalse);
      expect((only(deck).asProxy, only(deck).proxies, only(deck).toBuy), (true, 2, 0));
      expect(store.proxyOff(deck, only(deck)), 0);
      expect((only(deck).asProxy, only(deck).toBuy, e.proxy), (false, 2, false));
    });

    test('Füllen echte Karten die Zeile, gilt „Als Proxy spielen“ nicht mehr', () {
      final deck = store.createDeck(Game.yugioh, 'Test', [(2, 'Bone Archfiend')]);
      store.proxyOn(deck, only(deck));
      expect((only(deck).proxy, only(deck).proxies, only(deck).toBuy), (true, 2, 0));
      // Zwei echte kommen dazu, etwa aus dem Scan: Die Markierung fällt weg,
      // die Stückzahl bleibt.
      final e = library.add(bone(), quantity: 2);
      expect((only(deck).proxy, only(deck).missing, only(deck).quantity), (false, 0, 2));
      // Fehlt später wieder eine, steht sie zum Kauf da statt still als Proxy.
      library.setQuantity(e, 1);
      expect((only(deck).proxy, only(deck).toBuy), (false, 1));
    });

    test('Füllen erst mehrere Einträge zusammen die Zeile, fällt die Markierung erst dann', () {
      // Die Zeile in anderer Schreibweise: Gezählt wird je Kartenname wie
      // im Abgleich mit der Bibliothek, über alle Einträge der Karte.
      final deck = store.createDeck(Game.yugioh, 'Test', [(2, 'bone archfiend')]);
      store.proxyOn(deck, only(deck));
      library.add(bone());
      expect(only(deck).proxy, isTrue, reason: 'eine fehlt noch');
      library.add(bone(), condition: 'EX');
      expect((only(deck).proxy, only(deck).missing), (false, 0));
    });

    test('Weniger im Deck: Fehlt nichts mehr, gilt auch der Proxy nicht mehr', () {
      library.add(bone());
      final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'Bone Archfiend')]);
      store.proxyOn(deck, only(deck));
      store.setLineQuantity(only(deck), 2);
      expect(only(deck).proxy, isTrue, reason: 'eine fehlt noch');
      store.setLineQuantity(only(deck), 1);
      expect((only(deck).proxy, only(deck).quantity), (false, 1));
    });

    test('Proxys aus der Bibliothek halten die Markierung, auch wenn sich die Bibliothek ändert', () {
      final e = library.add(bone());
      final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
      expect(store.proxyOn(deck, only(deck)).marked, 1);
      library.add(ash());
      expect((only(deck).proxy, only(deck).ownedProxy, e.proxy), (true, 1, true));
    });

    test('Markierte Zeile mit festgelegter Version nimmt auch den Proxy in anderer Version', () {
      library.add(bone());
      const other = CardCandidate(
        game: Game.yugioh,
        name: 'Bone Archfiend',
        setName: 'Anderes Set',
        setCode: 'ANDR-EN001',
        cardmarketId: 3,
      );
      library.markProxy(library.add(other), true);
      final deck = store.createDeck(Game.yugioh, 'Fest', const []);
      store.addCard(deck, 'Bone Archfiend', version: bone());
      expect(only(deck).asProxy, isFalse);
      expect(store.proxyOn(deck, only(deck)).marked, 0);
      final line = only(deck);
      expect((line.asProxy, line.ownedProxy, line.ownedOtherUsed, line.missing), (true, 1, 1, 0));
      expect(library.entries.where((x) => x.proxy).length, 1);
    });
  });

  test('Wertverlauf, Sicherung, Teilen und CSV', () {
    library.add(ash());
    library.markProxy(library.add(bone(), quantity: 2), true);
    final history = ValueHistory(db);
    history.record(library, now: DateTime(2026, 12, 10));
    final point = history.series([Game.yugioh]).single;
    expect(point.value, 20);
    expect(point.cards, 1);
    // Die Sicherung trägt den Proxy mit.
    final copy = ScanSession()..importBackup(library.exportBackup(), replace: true);
    expect(copy.entries.where((e) => e.proxy).single.quantity, 2);
    expect((jsonDecode(library.exportBackup())['entries'] as List).where((e) => e['proxy'] == true).length, 1);
    // Geteilte Sammlung: nur echte Karten.
    final shared = SharedCollection.fromLibrary('Stove', library.entries);
    expect([for (final e in shared.entries) e.card.name], ['Ash Blossom']);
  });
}
