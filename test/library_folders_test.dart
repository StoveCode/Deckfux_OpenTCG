// Ordner der Bibliothek und die Logik des Filterblatts.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/folder_sheet.dart';
import 'package:tcg_collector/library/library_filter.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

CardCandidate magic(String name, int id, {double? trend, double? foil, String? variant}) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      variant: variant,
      cardmarketId: id,
      price: trend == null && foil == null ? null : PriceInfo(trend: trend, trendFoil: foil),
    );

CardCandidate ygo(String name, int id, {double? trend}) => CardCandidate(
      game: Game.yugioh,
      name: name,
      setName: 'Testset',
      setCode: 'TEST-EN00$id',
      cardmarketId: id,
      price: trend == null ? null : PriceInfo(trend: trend),
    );

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ordner');
    path = '${dir.path}/t.sqlite';
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    dir.deleteSync(recursive: true);
  });

  AppDb open() {
    final db = AppDb.at(path);
    addTearDown(db.db.close);
    return db;
  }

  test('Datenbank aus 1.1.1: Einträge bleiben, Ordner kommen dazu', () {
    // Die Tabelle, wie Fassungen bis 1.1.1 sie anlegten: ohne folder_id.
    final old = sqlite3.open(path);
    old.execute('''
CREATE TABLE library (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, alternatives_json TEXT NOT NULL DEFAULT '[]',
  quantity INTEGER NOT NULL DEFAULT 1, condition TEXT NOT NULL DEFAULT 'NM', language TEXT NOT NULL DEFAULT 'EN',
  foil INTEGER NOT NULL DEFAULT 0, buy_price REAL, version_open INTEGER NOT NULL DEFAULT 0, added_at TEXT NOT NULL,
  rarity TEXT);''');
    for (final (i, c) in [magic('Adler', 1), ygo('Drache', 2)].indexed) {
      old.execute(
        'INSERT INTO library (card_json, quantity, condition, language, foil, buy_price, rarity, added_at) '
        'VALUES (?,?,?,?,?,?,?,?)',
        [jsonEncode(c.toJson()), i + 2, 'EX', 'DE', i == 0 ? 1 : 0, 1.5, i == 1 ? 'Secret Rare' : null, '2026-12-01T10:00:00.000'],
      );
    }
    old.close();

    final db = open();
    final columns = [for (final r in db.db.select('PRAGMA table_info(library)')) r['name']];
    expect(columns, contains('folder_id'));
    final lib = ScanSession(db);
    expect(lib.entries.length, 2);
    expect(lib.folders, isEmpty);
    final adler = lib.entries.firstWhere((e) => e.card.name == 'Adler');
    expect((adler.quantity, adler.condition, adler.language, adler.foil, adler.buyPrice, adler.folderId),
        (2, 'EX', 'DE', true, 1.5, null));
    final drache = lib.entries.firstWhere((e) => e.card.name == 'Drache');
    expect((drache.quantity, drache.rarity, drache.folderId), (3, 'Secret Rare', null));

    // Ein Ordner, eine Karte hinein: Nach dem Neustart liegt sie noch dort.
    final box = lib.addFolder('Kiste 1')!;
    lib.moveToFolder([adler], box.id);
    final again = ScanSession(db);
    expect(again.folders.single.name, 'Kiste 1');
    expect(again.folderName(again.entries.firstWhere((e) => e.card.name == 'Adler')), 'Kiste 1');
    expect(again.folderName(again.entries.firstWhere((e) => e.card.name == 'Drache')), isNull);
    expect(again.count, 5);
  });

  test('Ordner anlegen, umbenennen, sortieren und löschen', () {
    final lib = ScanSession(open());
    final b10 = lib.addFolder(' Kiste 10 ')!;
    final b2 = lib.addFolder('Kiste 2')!;
    final mappe = lib.addFolder('Tauschmappe')!;
    expect(lib.addFolder('   '), isNull);
    expect(identical(lib.addFolder('kiste 2'), b2), isTrue, reason: 'gleicher Name, kein zweiter Ordner');
    expect([for (final f in lib.folders) f.name], ['Kiste 2', 'Kiste 10', 'Tauschmappe']);

    expect(lib.renameFolder(mappe, 'Kiste 10'), isFalse, reason: 'Name ist vergeben');
    expect(lib.renameFolder(mappe, ''), isFalse);
    expect(lib.renameFolder(mappe, 'Album'), isTrue);
    expect(lib.renameFolder(b2, 'KISTE 2'), isTrue, reason: 'nur die Schreibweise des eigenen Namens');
    expect([for (final f in lib.folders) f.name], ['Album', 'KISTE 2', 'Kiste 10']);

    // Zwei Exemplare derselben Karte: eins im Ordner, eins ohne. Fällt der
    // Ordner weg, sind es wieder zwei Exemplare in einem Eintrag.
    final a = lib.add(magic('Adler', 1, trend: 2), quantity: 2);
    final inBox = lib.moveCopies(a, b10.id, 1);
    expect(lib.entries.length, 2);
    expect((a.quantity, a.folderId, inBox.quantity, inBox.folderId), (1, null, 1, b10.id));
    lib.deleteFolder(b10);
    expect([for (final f in lib.folders) f.name], ['Album', 'KISTE 2']);
    expect(lib.entries.length, 1);
    expect((lib.entries.single.quantity, lib.entries.single.folderId), (2, null));
    expect(ScanSession(open()).entries.single.quantity, 2);
  });

  test('Ordnerblatt mit gewähltem Spiel: Die Zeilen zählen nur dessen Karten, Löschen den ganzen Ordner', () {
    final lib = ScanSession(open());
    final box = lib.addFolder('Kiste')!;
    lib.add(magic('Adler', 1, trend: 2), quantity: 2, folderId: box.id);
    lib.add(ygo('Kuriboh', 2, trend: 1), folderId: box.id);
    lib.add(ygo('Dunkler Magier', 3, trend: 5));
    expect(LibraryFolders(lib).summary(box.id), '3 Karten · ${formatEuro(5)}');
    final magicOnly = LibraryFolders(lib, game: Game.magic);
    expect(magicOnly.summary(box.id), '2 Karten · ${formatEuro(4)}');
    expect(magicOnly.summary(null), '2 Karten · ${formatEuro(4)}');
    expect(LibraryFolders(lib, game: Game.yugioh).summary(LibraryFilter.noFolder), '1 Karte · ${formatEuro(5)}');
    expect(magicOnly.deleteQuestion(box.id), contains('Die 3 Karten darin bleiben'));
  });

  test('Verschieben: mehrere auf einmal, gleiche Exemplare am Ziel gehen zusammen', () {
    final lib = ScanSession(open());
    final box = lib.addFolder('Kiste')!;
    final a = lib.add(magic('Adler', 1, trend: 2), quantity: 3);
    final b = lib.add(magic('Biber', 2, trend: 1));
    expect(lib.moveToFolder([a, b], box.id), 4);
    expect(lib.moveToFolder([a, b], box.id), 0, reason: 'liegt schon dort');
    // Ein neuer Scan derselben Karte liegt in keinem Ordner.
    final fresh = lib.add(magic('Adler', 1, trend: 2));
    expect(identical(fresh, a), isFalse);
    expect((fresh.folderId, fresh.quantity, a.quantity), (null, 1, 3));
    expect(lib.count, 5);
    // In den Ordner gelegt, geht er im vorhandenen Eintrag auf.
    final target = lib.moveCopies(fresh, box.id, 1);
    expect(identical(target, a), isTrue);
    expect(a.quantity, 4);
    expect(lib.entries.length, 2);
    // Zwei von vier wieder heraus.
    final out = lib.moveCopies(a, null, 2);
    expect((a.quantity, out.quantity, out.folderId), (2, 2, null));
    final again = ScanSession(open());
    expect(again.count, 5);
    expect(again.entries.where((e) => e.folderId == box.id).fold<int>(0, (n, e) => n + e.quantity), 3);
  });

  test('Verschieben rückgängig: Jede Karte kommt in ihren Ordner zurück, auch wenn sie am Ziel aufgegangen ist', () {
    final db = open();
    final lib = ScanSession(db);
    final kiste = lib.addFolder('Kiste')!, mappe = lib.addFolder('Mappe')!, ziel = lib.addFolder('Ziel')!;
    final ausKiste = lib.add(magic('Adler', 1, trend: 2), quantity: 2, folderId: kiste.id);
    final ausMappe = lib.add(magic('Adler', 1, trend: 2), folderId: mappe.id);
    final biber = lib.add(magic('Biber', 2, trend: 1));
    lib.add(magic('Adler', 1, trend: 2), folderId: ziel.id);
    Map<(String, String?), int> places(ScanSession s) => {for (final e in s.entries) (e.card.name, s.folderName(e)): e.quantity};
    final before = places(lib);
    expect(before, {('Adler', 'Kiste'): 2, ('Adler', 'Mappe'): 1, ('Biber', null): 1, ('Adler', 'Ziel'): 1});

    final log = <(int, int?, int)>[];
    expect(lib.moveToFolder([ausKiste, ausMappe, biber], ziel.id, log: log), 4);
    expect(places(lib), {('Adler', 'Ziel'): 4, ('Biber', 'Ziel'): 1});
    lib.undoMove(log);
    expect(places(lib), before);
    expect(places(ScanSession(db)), before);
  });

  test('Neueste zuerst: Ein abgetrennter Teil bleibt beim Tag, an dem die Karte dazukam', () {
    final db = open();
    final lib = ScanSession(db);
    final adler = lib.add(magic('Adler', 1), quantity: 3);
    lib.add(magic('Biber', 2));
    // Der Adler kam vor gut einem Monat dazu, der Biber eben.
    db.db.execute('UPDATE library SET added_at = ? WHERE id = ?', ['2026-11-01T10:00:00.000', adler.id]);
    final again = ScanSession(db);
    expect([for (final e in again.entries) e.card.name], ['Biber', 'Adler']);
    // Ein Exemplar in einen Ordner: Der neue Teil ist jünger nach der Nummer,
    // nicht nach dem Tag.
    again.moveCopies(again.entries.firstWhere((e) => e.card.name == 'Adler'), again.addFolder('Kiste')!.id, 1);
    expect([for (final e in ScanSession(db).entries) e.card.name], ['Biber', 'Adler', 'Adler']);
  });

  test('Sicherung nimmt Ordner mit, auch leere; alte Sicherungen gehen weiter', () {
    final lib = ScanSession(open());
    final box = lib.addFolder('Kiste')!;
    lib.addFolder('Leer');
    lib.moveToFolder([lib.add(magic('Adler', 1), quantity: 2)], box.id);
    lib.add(magic('Biber', 2));
    final backup = lib.exportBackup();
    expect(jsonDecode(backup)['version'], 7);

    final other = ScanSession();
    other.addFolder('Fremd');
    expect(other.importBackup(backup, replace: true), 2);
    expect([for (final f in other.folders) f.name], ['Kiste', 'Leer']);
    expect(other.folderName(other.entries.firstWhere((e) => e.card.name == 'Adler')), 'Kiste');
    expect(other.folderName(other.entries.firstWhere((e) => e.card.name == 'Biber')), isNull);

    // Dazu einlesen: vorhandene Ordner bleiben, gleiche Namen werden eins.
    final third = ScanSession(AppDb.at('${dir.path}/zwei.sqlite'));
    third.addFolder('kiste');
    third.addFolder('Eigen');
    third.importBackup(backup, replace: false);
    expect([for (final f in third.folders) f.name], ['Eigen', 'kiste', 'Leer']);
    expect(third.folderName(third.entries.firstWhere((e) => e.card.name == 'Adler')), 'kiste');

    // Sicherung aus 1.1.1, ohne Ordner.
    final old = jsonDecode(backup) as Map<String, dynamic>
      ..remove('folders')
      ..['version'] = 3;
    for (final e in (old['entries'] as List).cast<Map<String, dynamic>>()) {
      e.remove('folder');
    }
    final fourth = ScanSession()..importBackup(jsonEncode(old), replace: true);
    expect(fourth.folders, isEmpty);
    expect(fourth.count, 3);
  });

  group('Filter', () {
    SessionEntry entry(CardCandidate c, {String condition = 'NM', String language = 'EN', bool foil = false, String? rarity, int? folder}) =>
        SessionEntry(c, condition: condition, language: language, foil: foil, rarity: rarity, folderId: folder);

    test('Wert: ab, bis, ohne Preis fällt heraus, Foil zählt mit dem Foil-Preis', () {
      final cheap = entry(magic('A', 1, trend: 0.4));
      final mid = entry(magic('B', 2, trend: 10));
      final foil = entry(magic('C', 3, trend: 2, foil: 25), foil: true);
      final none = entry(magic('D', 4));
      final f = LibraryFilter()..minValue = 10;
      expect([cheap, mid, foil, none].where(f.matches), [mid, foil]);
      f
        ..minValue = null
        ..maxValue = 1;
      expect([cheap, mid, foil, none].where(f.matches), [cheap]);
      f
        ..minValue = 5
        ..maxValue = 12;
      expect([cheap, mid, foil, none].where(f.matches), [mid]);
      expect(f.count, 1);
      expect(LibraryFilter().matches(none), isTrue);
    });

    test('Zustand, Sprache, Foil und Ordner', () {
      final a = entry(magic('A', 1), condition: 'NM', language: 'DE', folder: 7);
      final b = entry(magic('B', 2), condition: 'EX', language: 'EN', foil: true);
      final c = entry(ygo('C', 3), condition: 'PL', language: 'DE');
      final all = [a, b, c];
      final f = LibraryFilter()..conditions.addAll(['NM', 'EX']);
      expect(all.where(f.matches), [a, b]);
      f.languages.add('DE');
      expect(all.where(f.matches), [a], reason: 'zwischen den Gruppen gilt beides');
      f.clearSheet();
      f.foil = true;
      expect(all.where(f.matches), [b]);
      f.foil = false;
      expect(all.where(f.matches), [a, c], reason: 'Yu-Gi-Oh hat kein Foil und zählt als ohne');
      f.clearSheet();
      f.folder = 7;
      expect(all.where(f.matches), [a]);
      f.folder = LibraryFilter.noFolder;
      expect(all.where(f.matches), [b, c]);
      expect(f.count, 0, reason: 'der Ordner zählt nicht zum Filterblatt');
      expect(f.any, isTrue);
      f.clear();
      expect(f.any, isFalse);
    });

    test('Version ungeprüft: nur Einträge, deren Version offen ist', () {
      final open = SessionEntry(magic('A', 1), versionOpen: true);
      final sure = entry(magic('B', 2));
      final f = LibraryFilter()..unverified = true;
      expect([open, sure].where(f.matches), [open]);
      expect(f.count, 1);
      f.clearSheet();
      expect(f.unverified, isFalse);
      expect([open, sure].where(f.matches), [open, sure]);
    });

    test('Set: mehrere zugleich, leer für alle', () {
      CardCandidate inSet(String name, String set) => CardCandidate(game: Game.magic, name: name, setName: set);
      final a = entry(inSet('A', 'Kaldheim'));
      final b = entry(inSet('B', 'Zendikar Rising'));
      final c = entry(inSet('C', 'Testset'));
      final f = LibraryFilter()..sets.addAll(['Kaldheim', 'Zendikar Rising']);
      expect([a, b, c].where(f.matches), [a, b]);
      expect(f.count, 1, reason: 'die Sets sind eine Gruppe des Blatts');
      f.clearSheet();
      expect(f.sets, isEmpty);
      expect([a, b, c].where(f.matches), [a, b, c]);
    });

    test('Seltenheit: Magic aus dem Druck, Yu-Gi-Oh von Hand', () {
      final rare = entry(magic('A', 1, variant: 'Rare, Full Art'));
      final mythicScan = entry(magic('B', 2, variant: 'Mythic'));
      final mythicSearch = entry(magic('C', 3, variant: 'Mythic Rare'));
      final promo = entry(magic('D', 4, variant: 'Full Art'));
      final secret = entry(ygo('E', 5), rarity: 'Secret Rare');
      final ygoRare = entry(ygo('F', 6), rarity: 'Rare');
      final ygoNone = entry(ygo('G', 7));
      final all = [rare, mythicScan, mythicSearch, promo, secret, ygoRare, ygoNone];
      expect([for (final e in all) LibraryFilter.rarityOf(e)], ['Rare', 'Mythic', 'Mythic', null, 'Secret Rare', 'Rare', null]);
      expect(LibraryFilter.raritiesIn(all), ['Rare', 'Mythic', 'Secret Rare', LibraryFilter.noRarity]);
      expect(LibraryFilter.raritiesIn([promo, ygoNone]), isEmpty, reason: 'ohne jede Angabe gibt es nichts zu filtern');
      final f = LibraryFilter()..rarities.add('Mythic');
      expect(all.where(f.matches), [mythicScan, mythicSearch]);
      f.rarities
        ..clear()
        ..addAll(['Rare', LibraryFilter.noRarity]);
      expect(all.where(f.matches), [rare, promo, ygoRare, ygoNone]);
    });

    test('Farbe: eine der gewählten genügt, farblos eigens, unbekannt passt nie', () {
      final colors = {'Rot': 'R', 'Gold': 'RG', 'Blau': 'U', 'Artefakt': '', 'Fehlt': '?'};
      final all = [
        for (final (i, n) in ['Rot', 'Gold', 'Blau', 'Artefakt', 'Fehlt', 'Neu'].indexed) entry(magic(n, i + 1)),
        entry(ygo('Drache', 9)),
      ];
      List<String> names(LibraryFilter f) =>
          [for (final e in all) if (f.matches(e, colorsOf: (n) => colors[n])) e.card.name];
      final f = LibraryFilter()..colors.add('G');
      expect(names(f), ['Gold']);
      f.colors.add('U');
      expect(names(f), ['Gold', 'Blau']);
      f.colors
        ..clear()
        ..add(LibraryFilter.colorless);
      expect(names(f), ['Artefakt']);
      f.colors.add('R');
      expect(names(f), ['Rot', 'Gold', 'Artefakt']);
    });

    test('Beschriftungen auf Deutsch und Englisch', () {
      final f = LibraryFilter()..minValue = 10;
      expect(f.valueLabel, 'ab 10 €');
      f.maxValue = 12.5;
      expect(f.valueLabel, '10 € bis 12,50 €');
      f.minValue = null;
      expect(f.valueLabel, 'bis 12,50 €');
      appLanguage = AppLanguage.en;
      expect(f.valueLabel, 'up to €12.50');
      f
        ..minValue = 5
        ..maxValue = null;
      expect(f.valueLabel, '€5 and up');
      expect(LibraryFilter.languagesIn([entry(magic('A', 1), language: 'JP'), entry(magic('B', 2), language: 'DE')]), ['DE', 'JP']);
    });

    test('meldet Änderungen', () {
      final f = LibraryFilter();
      var calls = 0;
      f.addListener(() => calls++);
      f.foil = true;
      f.changed();
      f.clear();
      expect(calls, 2);
      expect(f.foil, isNull);
    });
  });
}
