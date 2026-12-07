// CSV-Dateien aus ManaBox, Dragon Shield und Delver Lens lesen und
// schreiben. Die Beispielzeilen folgen den Kopfzeilen und Werten aus den
// Quellen, die in lib/library/csv_exchange.dart genannt sind; eine eigene
// Exportdatei aus einer der Apps lag nicht vor.
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/csv_exchange.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const manaBox = 'Binder Name,Binder Type,Name,Set code,Set name,Collector number,Foil,Rarity,Quantity,ManaBox ID,'
    'Scryfall ID,Purchase price,Misprint,Altered,Condition,Language,Purchase price currency\r\n'
    'Tauschordner,binder,Wall of Omens,ROE,Rise of the Eldrazi,53,normal,uncommon,2,12345,'
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0001,0.45,false,false,near_mint,en,EUR\r\n'
    'Tauschordner,binder,"Ajani, Nacatl Pariah // Ajani, Nacatl Avenger",MH3,Modern Horizons 3,237,foil,mythic,1,95071,'
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0002,12.5,false,false,light_played,de,USD\r\n'
    'Kiste,binder,Sol Ring,CMM,Commander Masters,410,etched,uncommon,1,777,'
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0003,0.0,false,false,mint,ja,EUR\r\n'
    'Wünsche,list,Black Lotus,LEA,Limited Edition Alpha,232,normal,rare,1,1,'
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0004,0.0,false,false,near_mint,en,EUR\r\n';

const dragonShield = '"sep=,"\n'
    'Folder Name,Quantity,Trade Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Language,'
    'Price Bought,Date Bought\n'
    'Mappe 1,3,0,Lightning Bolt,M11,Magic 2011,149,NearMint,Normal,English,0.50,12/01/2026\n'
    'Mappe 1,1,1,"Jace, the Mind Sculptor",WWK,Worldwake,31,Excellent,Foil,German,80.00,12/01/2026\n'
    'Mappe 2,1,0,Sol Ring,CMM,Commander Masters,410,LightPlayed,Etched,English,1.00,12/01/2026\n'
    ',,,,,,,,,,,\n';

// Aufbau, wie ihn MTG Desktop Companion für Delver Lens kennt: frei gewählte
// Spalten, Semikolon mit Leerzeichen.
const delverLens = "Name; Edition; Price; Language; Collector's number; Condition; Currency; Edition code; Foil; "
    'List name; Quantity; Scryfall ID\n'
    'Wall of Omens; Rise of the Eldrazi; 0,45; English; 53; Near Mint; EUR; ROE; ; Scan 1; 2; '
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0001\n'
    'Sol Ring; Commander Masters; 1,20; German; 410; Moderately Played; EUR; CMM; Foil; Scan 1; 1x; '
    '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0003\n';

CardCandidate magic(String name, String set, String number, int id, {String setName = 'Set', double trend = 1}) =>
    CardCandidate(
      game: Game.magic,
      name: name,
      setName: setName,
      setCode: set,
      collectorNumber: number,
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

ScanResult found(List<CardCandidate> cands, {Game game = Game.magic}) =>
    ScanResult(game: game, confidence: Confidence.auswahl, candidates: cands, summary: '');

void main() {
  group('Lesen', () {
    test('ManaBox: Spalten nach Namen, Ordner, Foil, Zustand, Sprache; Wunschliste bleibt draußen', () {
      final f = CsvFile.read(manaBox);
      expect(f.source, CsvSource.manaBox);
      expect(f.game, Game.magic);
      expect(f.cards, hasLength(3));
      expect(f.wishRows, 1);
      expect(f.copies, 4);
      final wall = f.cards[0];
      expect(wall.line, 2);
      expect(wall.name, 'Wall of Omens');
      expect(wall.setCode, 'ROE');
      expect(wall.setName, 'Rise of the Eldrazi');
      expect(wall.number, '53');
      expect(wall.quantity, 2);
      expect(wall.foil, isFalse);
      expect(wall.condition, 'NM');
      expect(wall.language, 'EN');
      expect(wall.buyPrice, 0.45);
      expect(wall.folder, 'Tauschordner');
      expect(wall.scryfallId, '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0001');
      final ajani = f.cards[1];
      expect(ajani.name, 'Ajani, Nacatl Pariah // Ajani, Nacatl Avenger', reason: 'Komma im Namen steht in Anführungszeichen');
      expect(ajani.foil, isTrue);
      expect(ajani.condition, 'LP');
      expect(ajani.language, 'DE');
      expect(ajani.buyPrice, isNull, reason: 'Einkaufspreis nur, wenn er in Euro dasteht');
      final ring = f.cards[2];
      expect(ring.foil, isTrue, reason: 'etched zählt als Foil');
      expect(ring.condition, 'MT');
      expect(ring.language, 'JP');
      expect(ring.buyPrice, isNull, reason: '0 heißt: kein Einkaufspreis');
      expect(ring.folder, 'Kiste');
    });

    test('ManaBox: die Kopfzeile einer älteren Fassung mit großen Anfangsbuchstaben', () {
      final f = CsvFile.read('Name,Set Code,Set Name,Collector Number,Foil,Rarity,Quantity,ManaBox ID,Scryfall ID,'
          'Purchase Price,Misprint,Altered,Condition,Language,Purchase Price Currency\n'
          'Plains,ZEN,Zendikar,230,normal,common,4,1,abc,0.1,false,false,played,en,EUR\n');
      expect(f.source, CsvSource.manaBox);
      expect(f.cards.single.setCode, 'ZEN');
      expect(f.cards.single.number, '230');
      expect(f.cards.single.condition, 'PL');
      expect(f.cards.single.buyPrice, 0.1);
    });

    test('Dragon Shield: Trennzeichen in Zeile 1, Leerzeile am Ende, Printing und Sprache als Wörter', () {
      final f = CsvFile.read(dragonShield);
      expect(f.source, CsvSource.dragonShield);
      expect(f.game, isNull, reason: 'Dragon Shield führt mehrere Spiele');
      expect(f.cards, hasLength(3));
      final bolt = f.cards[0];
      expect(bolt.line, 3);
      expect((bolt.name, bolt.setCode, bolt.number, bolt.quantity), ('Lightning Bolt', 'M11', '149', 3));
      expect((bolt.condition, bolt.foil, bolt.language, bolt.folder), ('NM', false, 'EN', 'Mappe 1'));
      expect(bolt.buyPrice, isNull, reason: 'die Datei nennt keine Währung');
      final jace = f.cards[1];
      expect((jace.name, jace.condition, jace.foil, jace.language), ('Jace, the Mind Sculptor', 'EX', true, 'DE'));
      expect((f.cards[2].condition, f.cards[2].foil, f.cards[2].folder), ('LP', true, 'Mappe 2'));
    });

    test('Dragon Shield mit Yu-Gi-Oh: Druckcodes verraten das Spiel', () {
      final f = CsvFile.read('Folder Name,Quantity,Trade Quantity,Card Name,Set Code,Set Name,Card Number,Condition,'
          'Printing,Language,Price Bought,Date Bought\n'
          'Box,1,0,Dark Magician,LOB,Legend of Blue Eyes White Dragon,LOB-EN005,NearMint,Normal,English,0,\n'
          'Box,2,0,Kuriboh,MRD,Metal Raiders,MRD-071,Good,Normal,German,0,\n');
      expect(f.game, Game.yugioh);
      expect(f.cards.first.number, 'LOB-EN005');
    });

    test('Delver Lens: frei gewählte Spalten mit Semikolon, „1x“ als Stückzahl', () {
      final f = CsvFile.read(delverLens);
      expect(f.source, CsvSource.delverLens);
      expect(f.game, Game.magic);
      expect(f.cards, hasLength(2));
      final wall = f.cards[0];
      expect((wall.name, wall.setName, wall.setCode, wall.number), ('Wall of Omens', 'Rise of the Eldrazi', 'ROE', '53'));
      expect((wall.quantity, wall.foil, wall.condition, wall.language, wall.folder), (2, false, 'NM', 'EN', 'Scan 1'));
      expect(wall.buyPrice, isNull, reason: '„Price“ ist bei Delver Lens der Marktpreis, kein Einkaufspreis');
      final ring = f.cards[1];
      expect((ring.quantity, ring.foil, ring.condition, ring.language), (1, true, 'GD', 'DE'));
    });

    test('Delver Lens: nur Zustand, Foil, Sprache, Stückzahl und Kennung des Drucks', () {
      final f = CsvFile.read('Condition,Foil,Language,Quantity,Scryfall ID\n'
          'Near Mint,,English,2,7C1EE3C3-1D5C-4F7B-8A4C-0F3B0A0F0001\n'
          'Heavily Played,Foil,English,1,7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0003\n');
      expect(f.game, Game.magic);
      expect(f.cards, hasLength(2));
      expect(f.cards[0].name, isEmpty);
      expect(f.cards[0].scryfallId, '7c1ee3c3-1d5c-4f7b-8a4c-0f3b0a0f0001');
      expect((f.cards[1].condition, f.cards[1].foil), ('PL', true));
      final named = f.cards[0].withPrint(name: 'Wall of Omens', setCode: 'ROE', number: '53');
      expect((named.name, named.setCode, named.number, named.quantity), ('Wall of Omens', 'ROE', '53', 2));
    });

    test('Tabelle aus anderer Quelle: Tabulator, BOM, „Set“ als Name oder Kürzel, Feld mit Zeilenumbruch', () {
      final f = CsvFile.read('﻿Count\tName\tSet\tNote\n'
          '2\tPlains\tZendikar Rising\t"zwei\nZeilen"\n'
          '1\tIsland\tznr\t\n'
          '0\tSwamp\tznr\t\n');
      expect(f.source, CsvSource.other);
      expect(f.game, isNull);
      expect(f.cards, hasLength(2), reason: 'Stückzahl 0 fällt weg');
      expect((f.cards[0].setCode, f.cards[0].setName, f.cards[0].quantity), (null, 'Zendikar Rising', 2));
      expect((f.cards[1].setCode, f.cards[1].line), ('ZNR', 4));
    });

    test('ohne Spalte für den Kartennamen: verständlicher Fehler', () {
      expect(() => CsvFile.read('a,b,c\n1,2,3\n'), throwsFormatException);
      expect(() => CsvFile.read(''), throwsFormatException);
      // Nur die Kopfzeile: lesbar, aber leer.
      expect(CsvFile.read('Name,Quantity\n').cards, isEmpty);
    });
  });

  group('Version finden', () {
    final roe = magic('Wall of Omens', 'ROE', '53', 1, setName: 'Rise of the Eldrazi', trend: 2);
    final ema = magic('Wall of Omens', 'EMA', '34', 2, setName: 'Eternal Masters', trend: 1);
    final plist = magic('Wall of Omens', 'PLST', 'ROE-53', 3, setName: 'The List', trend: 3);
    final all = found([roe, ema, plist]);
    CsvCard row({String? set, String? number, String? setName}) =>
        CsvCard(line: 2, name: 'Wall of Omens', setCode: set, number: number, setName: setName);

    test('Set-Kürzel und Nummer legen den Druck fest', () {
      final m = matchCsvCard(row(set: 'EMA', number: '034'), all, () => fail('keine Ersatzwahl nötig'))!;
      expect(m.card.cardmarketId, 2);
      expect(m.versionOpen, isFalse);
      expect(m.alternatives, isEmpty);
    });

    test('nur das Kürzel: mehrere Drucke im Set bleiben offen', () {
      final a = magic('Plains', 'ZEN', '230', 10), b = magic('Plains', 'ZEN', '231', 11);
      final m = matchCsvCard(const CsvCard(line: 2, name: 'Plains', setCode: 'ZEN'), found([a, b]), () => null)!;
      expect(m.card.cardmarketId, 10);
      expect(m.versionOpen, isTrue);
      expect(m.alternatives, hasLength(2));
      // Eine Nummer, die es im Set nicht gibt: Es bleibt beim Set.
      final other = matchCsvCard(const CsvCard(line: 2, name: 'Plains', setCode: 'ZEN', number: '999'), found([a, b]), () => null)!;
      expect(other.versionOpen, isTrue);
    });

    test('Name des Sets, wenn das Kürzel fehlt oder nicht passt', () {
      expect(matchCsvCard(row(setName: 'eternal masters'), all, () => null)!.card.cardmarketId, 2);
      expect(matchCsvCard(row(set: 'XXX', setName: 'Rise of the Eldrazi'), all, () => null)!.card.cardmarketId, 1);
    });

    test('ohne Set gilt die Wahl wie bei einer Textliste, die Version bleibt offen', () {
      final m = matchCsvCard(row(), all, () => ema)!;
      expect(m.card.cardmarketId, 2);
      expect(m.versionOpen, isTrue);
      expect(m.alternatives, hasLength(3));
      expect(matchCsvCard(row(), all, () => null), isNull);
      expect(matchCsvCard(row(set: 'ROE'), found(const []), () => roe), isNull);
    });

    test('Yu-Gi-Oh: Druckcode ohne Rücksicht auf das Sprachkürzel, sonst der Anfang des Codes', () {
      CardCandidate ygo(String code, int id) =>
          CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: code, setCode: code, cardmarketId: id);
      final r = found([ygo('LOB-EN005', 1), ygo('SDY-006', 2), ygo('LOB-EN999', 3)], game: Game.yugioh);
      CsvCard dm({String? set, String? number}) => CsvCard(line: 2, name: 'Dark Magician', setCode: set, number: number);
      expect(matchCsvCard(dm(set: 'LOB', number: 'LOB-DE005'), r, () => null)!.card.cardmarketId, 1);
      expect(matchCsvCard(dm(number: 'SDY-EN006'), r, () => null)!.card.cardmarketId, 2);
      final bySet = matchCsvCard(dm(set: 'LOB'), r, () => null)!;
      expect(bySet.versionOpen, isTrue);
      expect(bySet.alternatives.map((c) => c.cardmarketId), [1, 3]);
    });
  });

  group('Schreiben', () {
    SessionEntry entry(CardCandidate c, {int n = 1, String cond = 'NM', String lang = 'EN', bool foil = false, double? buy}) =>
        SessionEntry(c, quantity: n, condition: cond, language: lang, foil: foil, buyPrice: buy, addedAt: DateTime(2026, 12, 7));
    final wall = entry(magic('Wall of Omens', 'ROE', '53', 1, setName: 'Rise of the Eldrazi'), n: 2, buy: 0.45);
    final ajani = entry(magic('Ajani, Nacatl Pariah', 'MH3', '237', 2, setName: 'Modern Horizons 3'),
        cond: 'LP', lang: 'DE', foil: true);
    final magician = entry(
      const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes', setCode: 'LOB-EN005'),
      cond: 'GD',
    );

    test('ManaBox: nur die Spalten aus der Anleitung, nur Magic, wieder lesbar', () {
      final text = CsvExport.manaBox([wall, ajani, magician], scryfallId: (c) => c.setCode == 'ROE' ? 'id-roe' : null);
      final lines = text.split('\r\n');
      expect(lines.first,
          'Name,Set code,Set name,Collector number,Foil,Quantity,Scryfall ID,Purchase price,Condition,Language,Purchase price currency');
      expect(lines[1], 'Wall of Omens,ROE,Rise of the Eldrazi,53,normal,2,id-roe,0.45,near_mint,en,EUR');
      expect(lines[2], '"Ajani, Nacatl Pariah",MH3,Modern Horizons 3,237,foil,1,,,light_played,de,');
      expect(lines, hasLength(3), reason: 'Yu-Gi-Oh bleibt draußen');
      final back = CsvFile.read(text);
      expect(back.source, CsvSource.manaBox);
      expect(back.cards.map((c) => (c.name, c.setCode, c.number, c.quantity, c.foil, c.condition, c.language, c.buyPrice)), [
        ('Wall of Omens', 'ROE', '53', 2, false, 'NM', 'EN', 0.45),
        ('Ajani, Nacatl Pariah', 'MH3', '237', 1, true, 'LP', 'DE', null),
      ]);
    });

    test('Dragon Shield: Zeile mit Trennzeichen, Ordner, Yu-Gi-Oh mit Druckcode, wieder lesbar', () {
      final text = CsvExport.dragonShield([wall, ajani, magician], folderName: (e) => identical(e, wall) ? 'Mappe, rot' : null);
      final lines = text.split('\r\n');
      expect(lines[0], '"sep=,"');
      expect(lines[1],
          'Folder Name,Quantity,Trade Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Language,Price Bought,Date Bought');
      expect(lines[2], '"Mappe, rot",2,0,Wall of Omens,ROE,Rise of the Eldrazi,53,NearMint,Normal,English,0.45,12/07/2026');
      expect(lines[3], 'Deckfux,1,0,"Ajani, Nacatl Pariah",MH3,Modern Horizons 3,237,LightPlayed,Foil,German,0.00,12/07/2026');
      expect(lines[4], 'Deckfux,1,0,Dark Magician,LOB,Legend of Blue Eyes,LOB-EN005,Good,Normal,English,0.00,12/07/2026');
      final back = CsvFile.read(text);
      expect(back.source, CsvSource.dragonShield);
      expect(back.cards.map((c) => (c.name, c.setCode, c.number, c.quantity, c.foil, c.condition, c.language, c.folder)), [
        ('Wall of Omens', 'ROE', '53', 2, false, 'NM', 'EN', 'Mappe, rot'),
        ('Ajani, Nacatl Pariah', 'MH3', '237', 1, true, 'LP', 'DE', 'Deckfux'),
        ('Dark Magician', 'LOB', 'LOB-EN005', 1, false, 'GD', 'EN', 'Deckfux'),
      ]);
    });

    test('Dateiname nennt App und Tag', () {
      expect(CsvExport.fileName(CsvSource.manaBox, DateTime(2026, 12, 7)), 'Deckfux-ManaBox-2026-12-07.csv');
      expect(CsvExport.fileName(CsvSource.dragonShield, DateTime(2026, 1, 3)), 'Deckfux-DragonShield-2026-01-03.csv');
    });
  });
}
