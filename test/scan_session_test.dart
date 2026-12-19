import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

CardCandidate c(int id, double? trend) => CardCandidate(
      game: Game.yugioh,
      name: 'Dingirsu, the Orcust of the Evening Star',
      setName: 'Magnificent Maestros',
      setCode: 'MAMS-EN036',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  bibliothekTests();
  test('gleiche Karte zählt hoch, Summe rechnet mit Stückzahl', () {
    final s = ScanSession();
    final a = s.add(c(1, 0.5));
    final b = s.add(c(1, 0.5));
    s.add(c(2, 4));
    expect(identical(a, b), isTrue);
    expect(a.quantity, 2);
    expect(s.count, 3);
    expect(s.total, 5.0);
    s.setQuantity(a, 5);
    expect(s.total, 6.5);
    s.setQuantity(a, 0);
    expect(s.entries.length, 1);
  });

  test('Versionswechsel führt gleiche Versionen zusammen', () {
    final s = ScanSession();
    final alts = [c(1, 0.5), c(2, 4), c(3, null)];
    final open = s.add(alts[0], alternatives: alts, versionOpen: true);
    expect(s.openVersions, 1);
    final other = s.add(alts[1], alternatives: alts);
    s.chooseVersion(open, alts[1]);
    expect(s.entries.length, 1);
    expect(other.quantity, 2);
    expect(s.openVersions, 0);
    expect(s.total, 8.0);
  });
}

void bibliothekTests() {
  test('alte Sicherung: gelesener Text weicht dem Namen aus den Daten', () {
    final dir = Directory.systemTemp.createTempSync('sicherung');
    final db = AppDb.at('${dir.path}/t.sqlite');
    addTearDown(() {
      db.db.close();
      dir.deleteSync(recursive: true);
    });
    db.db.execute(
      "INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES ('mauer der omen', 'o1', 'Wall of Omens', 'Mauer der Omen')",
    );
    Map<String, dynamic> entry(String name, String? printed) => {
          'card': {'game': 'magic', 'name': name, 'printedName': ?printed, 'setName': 'Rise of the Eldrazi'},
          'quantity': 1,
        };
    String backup(int? version) => jsonEncode({
          'format': 'tcg-collector-bibliothek',
          'version': ?version,
          'entries': [
            entry('Wall of Omens', 'MAUER DER 0MEN'),
            entry('Borderland Ranger', 'Grenzlandwaldlaufer'),
            entry('Goldnight Redeemer', null),
          ],
        });
    // Der erste Start setzt das Merkzeichen der einmaligen Bereinigung.
    final s = ScanSession(db);
    expect(db.meta('namen_bereinigt'), '1');

    s.importBackup(backup(1), replace: true);
    final old = {for (final e in s.entries) e.card.name: e.card.printedName};
    expect(old['Wall of Omens'], 'Mauer der Omen');
    expect(old['Borderland Ranger'], isNull, reason: 'Daten kennen keinen deutschen Namen: englisch');
    expect(old['Goldnight Redeemer'], isNull);

    // Neue Sicherungen führen Namen aus den Daten: Sie bleiben stehen.
    s.importBackup(backup(2), replace: true);
    final neu = {for (final e in s.entries) e.card.name: e.card.printedName};
    expect(neu['Borderland Ranger'], 'Grenzlandwaldlaufer');
    // Version 3: Decks und Handel gehören zur Sicherung; seit Version 7
    // auch Einstellungen und Verläufe (test/backup_roundtrip_test.dart).
    expect(jsonDecode(s.exportBackup())['version'], 7);
  });

  test('Yu-Gi-Oh: Seltenheit für einzelne Exemplare desselben Drucks, die übrigen bleiben', () {
    final dir = Directory.systemTemp.createTempSync('seltenheit');
    final db = AppDb.at('${dir.path}/t.sqlite');
    addTearDown(() {
      db.db.close();
      dir.deleteSync(recursive: true);
    });
    final s = ScanSession(db);
    final box = s.addFolder('Kiste 1')!;
    final e = s.add(c(1, 0.5), quantity: 5, folderId: box.id, buyPrice: 2);
    Map<String?, int> byRarity(ScanSession x) => {for (final y in x.entries) y.rarity: y.quantity};
    // Zwei von fünf als Ultra Rare: eigener Eintrag mit denselben Angaben.
    final ultra = s.setRarity(e, 'Ultra Rare', count: 2);
    expect(identical(ultra, e), isFalse);
    expect((e.quantity, e.rarity), (3, null));
    expect((ultra.quantity, ultra.rarity, ultra.folderId, ultra.buyPrice), (2, 'Ultra Rare', box.id, 2));
    // Eins als Secret Rare, dann noch eins: Es kommt zum vorhandenen Eintrag.
    final secret = s.setRarity(e, 'Secret Rare', count: 1);
    expect(identical(s.setRarity(e, 'Secret Rare', count: 1), secret), isTrue);
    expect(byRarity(s), {null: 1, 'Ultra Rare': 2, 'Secret Rare': 2});
    // Ohne Stückzahl gilt die Wahl allen Exemplaren des Eintrags; der Eintrag
    // geht im gleichen auf.
    final all = s.setRarity(e, 'Ultra Rare');
    expect(identical(all, ultra), isTrue);
    expect(s.entries.contains(e), isFalse);
    expect(byRarity(s), {'Ultra Rare': 3, 'Secret Rare': 2});
    // Dieselbe Seltenheit noch einmal ändert nichts, mehr als da ist nimmt alle.
    expect(identical(s.setRarity(ultra, 'Ultra Rare', count: 1), ultra), isTrue);
    final none = s.setRarity(secret, null, count: 9);
    expect((none.quantity, none.rarity), (2, null));
    expect(byRarity(s), {'Ultra Rare': 3, null: 2});
    // Nichts geht verloren, auch nicht nach dem Neustart.
    expect(s.count, 5);
    expect(byRarity(ScanSession(db)), {'Ultra Rare': 3, null: 2});
    expect(ScanSession(db).entries.every((x) => x.folderId == box.id), isTrue);
  });

  test('Yu-Gi-Oh: Seltenheit von Hand, Exemplare aufteilen, gespeichert und in der Sicherung', () {
    final dir = Directory.systemTemp.createTempSync('seltenheit');
    final db = AppDb.at('${dir.path}/t.sqlite');
    addTearDown(() {
      db.db.close();
      dir.deleteSync(recursive: true);
    });
    final s = ScanSession(db);
    final e = s.add(c(1, 0.5), quantity: 3);
    // Ein Exemplar als Ultra Rare: eigener Eintrag, der alte hat noch zwei.
    final ultra = s.splitRarity(e, 'Ultra Rare');
    expect(e.quantity, 2);
    expect(ultra.quantity, 1);
    expect(ultra.rarity, 'Ultra Rare');
    // Noch eins in dieselbe Seltenheit: kommt zum vorhandenen Eintrag.
    expect(identical(s.splitRarity(e, 'Ultra Rare'), ultra), isTrue);
    expect(ultra.quantity, 2);
    expect(e.quantity, 1);
    // Das letzte Exemplar ändert nur seine Seltenheit.
    s.splitRarity(e, 'Secret Rare');
    expect({for (final x in s.entries) x.rarity: x.quantity}, {'Ultra Rare': 2, 'Secret Rare': 1});
    // Ein neuer Scan legt die Karte ohne Seltenheit ab, nicht in einen der Einträge.
    s.add(c(1, 0.5));
    expect({for (final x in s.entries) x.rarity: x.quantity}, {null: 1, 'Ultra Rare': 2, 'Secret Rare': 1});
    // Nach dem Neustart und in der Sicherung bleibt die Seltenheit.
    final again = ScanSession(db);
    expect({for (final x in again.entries) x.rarity: x.quantity}, {null: 1, 'Ultra Rare': 2, 'Secret Rare': 1});
    final copy = ScanSession()..importBackup(again.exportBackup(), replace: true);
    expect({for (final x in copy.entries) x.rarity: x.quantity}, {null: 1, 'Ultra Rare': 2, 'Secret Rare': 1});
  });

  test('Yu-Gi-Oh: Der Druckcode folgt der Sprache des Exemplars', () {
    final dir = Directory.systemTemp.createTempSync('sprache');
    final db = AppDb.at('${dir.path}/t.sqlite');
    addTearDown(() {
      db.db.close();
      dir.deleteSync(recursive: true);
    });
    db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
      1,
      'Dingirsu, the Orcust of the Evening Star',
      normYgoName('Dingirsu, the Orcust of the Evening Star'),
      jsonEncode({
        'card_sets': [
          {'set_name': 'Magnificent Maestros', 'set_code': 'MAMS-EN036'},
        ],
      }),
    ]);
    db.db.execute("INSERT INTO ygo_prints_de (id, set_code, set_name) VALUES (1, 'MAMS-DE036', 'Magnificent Maestros')");
    final s = ScanSession(db);
    final e = s.add(c(1, 0.5));
    expect(e.card.setCode, 'MAMS-EN036');
    e.language = 'DE';
    s.matchCodeToLanguage(e);
    expect(e.card.setCode, 'MAMS-DE036');
    e.language = 'EN';
    s.matchCodeToLanguage(e);
    expect(e.card.setCode, 'MAMS-EN036');
  });

  test('Textliste lesen und schreiben', () {
    expect(ScanSession.parseText('2 Wall of Omens\n4x Plains (ZEN)\nDingirsu, the Orcust of the Evening Star\n\n# Kommentar'), [
      (2, 'Wall of Omens'),
      (4, 'Plains'),
      (1, 'Dingirsu, the Orcust of the Evening Star'),
    ]);
    final s = ScanSession();
    s.add(c(1, 0.5));
    s.add(c(1, 0.5));
    expect(ScanSession.asText(s.entries), '2 Dingirsu, the Orcust of the Evening Star');
    expect(ScanSession.asText(s.entries, style: 'code'), '2 Dingirsu, the Orcust of the Evening Star (MAMS)');
    expect(ScanSession.asText(s.entries, style: 'cardmarket'),
        '2 Dingirsu, the Orcust of the Evening Star (Magnificent Maestros)');
  });

  test('Exportierte Listen: Set, Nummer, Markierungen und Überschriften fallen weg', () {
    expect(
      ScanSession.parseText('Commander\n1 Atraxa, Praetors\' Voice (ONE) 196\n\nDeck\n1 Sol Ring (C21) 263\n'
          '1x Arcane Signet (ELD) 331 *F*\n1 Rhystic Study [Draw]\nSideboard:\n1 Swords to Plowshares ^Removal^'),
      [
        (1, "Atraxa, Praetors' Voice"),
        (1, 'Sol Ring'),
        (1, 'Arcane Signet'),
        (1, 'Rhystic Study'),
        (1, 'Swords to Plowshares'),
      ],
    );
  });

  test('Textliste: Die Klammer am Ende kommt für sich, als Kürzel oder Name des Sets', () {
    expect(
      ScanSession.parseTextWithSets('2 Wall of Omens (ROE)\n1 Wall of Omens (Rise of the Eldrazi)\n3 Plains\n1 Sol Ring ()'),
      [
        (2, 'Wall of Omens', 'ROE'),
        (1, 'Wall of Omens', 'Rise of the Eldrazi'),
        (3, 'Plains', null),
        (1, 'Sol Ring', null),
      ],
    );
  });

  test('Textliste: Überschriften der kopierten Yu-Gi-Oh-Deckliste und „SB:“ von MTGO sind keine Karten', () {
    expect(
      ScanSession.parseText('Main Deck\n3 Ash Blossom & Joyous Spring\nExtra Deck\n1 Accesscode Talker\nSide Deck\n'
          '2 Nibiru, the Primal Being\nHauptdeck\n1 Pot of Desires\nMaindeck\n1 Sol Ring\nSB: 2 Pyroblast'),
      [
        (3, 'Ash Blossom & Joyous Spring'),
        (1, 'Accesscode Talker'),
        (2, 'Nibiru, the Primal Being'),
        (1, 'Pot of Desires'),
        (1, 'Sol Ring'),
        (2, 'Pyroblast'),
      ],
    );
  });

  test('Commander in exportierten Listen erkennen', () {
    // Arena: eigene Überschrift.
    expect(ScanSession.commandersIn("Commander\n1 Atraxa, Praetors' Voice (ONE) 196\n\nDeck\n1 Sol Ring"),
        ["Atraxa, Praetors' Voice"]);
    // Partner unter einer Überschrift mit Doppelpunkt.
    expect(ScanSession.commandersIn('Commanders:\n1 Thrasios, Triton Hero\n1 Tymna the Weaver\nDeck:\n1 Sol Ring'),
        ['Thrasios, Triton Hero', 'Tymna the Weaver']);
    // Moxfield und Archidekt markieren die Zeile.
    expect(ScanSession.commandersIn('1 Sol Ring\n1 Krenko, Mob Boss *CMDR*'), ['Krenko, Mob Boss']);
    expect(ScanSession.commandersIn('1x Sol Ring (C21) 263\n1x Krenko, Mob Boss (M13) 139 [Commander{top}]'),
        ['Krenko, Mob Boss']);
    // MTGO: nach der letzten Leerzeile, wenn es dann 100 Karten sind.
    expect(ScanSession.commandersIn('1 Sol Ring\n98 Mountain\n\n1 Krenko, Mob Boss'), ['Krenko, Mob Boss']);
    expect(ScanSession.commandersIn('4 Sol Ring\n56 Mountain\n\n1 Krenko, Mob Boss'), isEmpty,
        reason: 'kein EDH-Deck, nur ein Sideboard');
    expect(ScanSession.commandersIn('1 Sol Ring\n1 Krenko, Mob Boss'), isEmpty);
  });

  test('Sicherung exportieren und wieder einlesen', () {
    final a = ScanSession();
    final e = a.add(c(1, 0.5), alternatives: [c(1, 0.5), c(2, 4)], versionOpen: true);
    e
      ..condition = 'EX'
      ..foil = true
      ..buyPrice = 1.5;
    a.update(e);
    a.setQuantity(e, 3);
    final b = ScanSession();
    expect(b.importBackup(a.exportBackup(), replace: true), 1);
    final r = b.entries.single;
    expect(r.quantity, 3);
    expect(r.condition, 'EX');
    expect(r.foil, isTrue);
    expect(r.buyPrice, 1.5);
    expect(r.versionOpen, isTrue);
    expect(r.alternatives.length, 2);
    expect(r.card.cardmarketId, 1);
    expect(() => b.importBackup('{"foo":1}', replace: false), throwsFormatException);
  });
}
