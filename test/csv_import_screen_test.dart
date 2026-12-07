// Bibliothek: Importieren und Exportieren über das Menü, mit CSV-Dateien
// aus anderen Apps.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/import_export.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Liefert feste Versionen statt im Netz zu suchen.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  final Map<String, List<CardCandidate>> known = {};
  final List<(Game, String)> asked = [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async {
    asked.add((game, name));
    final hits = known[name] ?? const <CardCandidate>[];
    return ScanResult(
      game: game,
      confidence: hits.isEmpty ? Confidence.nichtGefunden : Confidence.auswahl,
      candidates: hits,
      summary: '',
    );
  }
}

CardCandidate magic(String name, String set, String number, int id, {double trend = 1}) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Set $set',
      setCode: set,
      collectorNumber: number,
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

const manaBox = 'Binder Name,Binder Type,Name,Set code,Set name,Collector number,Foil,Rarity,Quantity,ManaBox ID,'
    'Scryfall ID,Purchase price,Misprint,Altered,Condition,Language,Purchase price currency\n'
    'Tauschordner,binder,Wall of Omens,ROE,Rise of the Eldrazi,53,foil,uncommon,2,1,id-1,0.45,false,false,excellent,en,EUR\n'
    'Tauschordner,binder,Plains,ZEN,Zendikar,,normal,common,4,2,id-2,0.0,false,false,near_mint,en,EUR\n'
    'Kiste,binder,Gibt es nicht,XXX,Nirgends,1,normal,common,1,3,id-3,0.0,false,false,near_mint,en,EUR\n';

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    lookup.known['Wall of Omens'] = [magic('Wall of Omens', 'EMA', '34', 2), magic('Wall of Omens', 'ROE', '53', 1)];
    lookup.known['Plains'] = [magic('Plains', 'ZEN', '230', 10), magic('Plains', 'ZEN', '231', 11)];
    lookup.known['Lightning Bolt'] = [magic('Lightning Bolt', 'M11', '149', 20)];
  });

  tearDown(() {
    CsvTransfer.pick = null;
    CsvTransfer.share = null;
    activeGames = Game.values;
    appLanguage = AppLanguage.de;
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
  }

  Future<void> menu(WidgetTester tester, String entry) async {
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
  }

  testWidgets('Menü: Importieren und Exportieren statt einzelner Einträge, die Blätter passen aufs Handy', (tester) async {
    lib.add(magic('Wall of Omens', 'ROE', '53', 1));
    await open(tester);
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    expect(find.text('Importieren'), findsOneWidget);
    expect(find.text('Exportieren'), findsOneWidget);
    expect(find.text('Liste kopieren'), findsNothing);
    expect(find.text('Kartenliste einfügen'), findsNothing);
    await tester.tap(find.text('Importieren'));
    await tester.pumpAndSettle();
    expect(find.text('Kartenliste einfügen'), findsOneWidget);
    expect(find.text('CSV-Datei öffnen'), findsOneWidget);
    expect(find.text('Aus ManaBox, Dragon Shield oder Delver Lens'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();
    await menu(tester, 'Exportieren');
    for (final row in ['Nur Namen', 'Mit Set-Kürzel', 'Cardmarket-Format', 'Für ManaBox', 'Für Dragon Shield']) {
      expect(find.text(row), findsOneWidget);
    }
    expect(find.text('Exportiert wird, was gerade angezeigt wird: 1 Eintrag.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV aus ManaBox: erst zeigen, was in der Datei steht, dann mit Ordner, Zustand, Foil und Preis übernehmen',
      (tester) async {
    CsvTransfer.pick = () async => manaBox;
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Datei aus ManaBox'), findsOneWidget);
    expect(find.text('6 Karten in 2 Zeilen gefunden.'), findsOneWidget);
    expect(find.text('Der Ordner der Datei wird übernommen.'), findsOneWidget);
    expect(find.textContaining('Bei 1 Zeile legt die Datei die Version nicht fest. Sie steht danach'), findsOneWidget);
    expect(find.text('1 Zeile nicht gefunden:'), findsOneWidget);
    expect(find.text('Zeile 4: Gibt es nicht (XXX)'), findsOneWidget);
    expect(lib.entries, isEmpty, reason: 'vor der Bestätigung kommt nichts in die Bibliothek');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(find.text('6 Karten hinzugefügt.'), findsOneWidget);
    expect(lib.entries, hasLength(2));
    final wall = lib.entries.firstWhere((e) => e.card.name == 'Wall of Omens');
    expect(wall.card.cardmarketId, 1, reason: 'der Druck aus der Datei, nicht der erste Treffer');
    expect((wall.quantity, wall.foil, wall.condition, wall.buyPrice, wall.versionOpen), (2, true, 'EX', 0.45, false));
    expect(lib.folderName(wall), 'Tauschordner');
    final plains = lib.entries.firstWhere((e) => e.card.name == 'Plains');
    expect((plains.quantity, plains.versionOpen, plains.alternatives.length), (4, true, 2));
    expect(lib.folders.map((f) => f.name), ['Tauschordner'], reason: 'kein Ordner für die Zeile, die nicht gefunden wurde');
    // Dieselbe Datei noch einmal: Die Stückzahlen steigen, es entsteht nichts doppelt.
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(lib.entries, hasLength(2));
    expect(lib.entries.firstWhere((e) => e.card.name == 'Wall of Omens').quantity, 4);
  });

  testWidgets('CSV aus Dragon Shield: Die Datei nennt das Spiel nicht, die App fragt einmal', (tester) async {
    CsvTransfer.pick = () async => '"sep=,"\n'
        'Folder Name,Quantity,Trade Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Language,'
        'Price Bought,Date Bought\n'
        'Mappe 1,3,0,Lightning Bolt,M11,Magic 2011,149,NearMint,Normal,German,0.50,12/01/2026\n'
        ',,,,,,,,,,,\n';
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Welches Spiel?'), findsOneWidget);
    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
    expect(lookup.asked, [(Game.magic, 'Lightning Bolt')]);
    expect(find.text('Datei aus Dragon Shield'), findsOneWidget);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    final bolt = lib.entries.single;
    expect((bolt.quantity, bolt.language, bolt.condition, bolt.buyPrice), (3, 'DE', 'NM', null));
    expect(lib.folderName(bolt), 'Mappe 1');
  });

  testWidgets('CSV: unlesbare Datei, abgewähltes Spiel und Abbruch lassen die Bibliothek, wie sie ist', (tester) async {
    await open(tester);
    CsvTransfer.pick = () async => 'das ist keine Tabelle';
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Die Datei ließ sich nicht lesen:'), findsOneWidget);
    // ManaBox führt nur Magic; ist Magic abgewählt, sagt die App das.
    activeGames = const [Game.yugioh];
    CsvTransfer.pick = () async => manaBox;
    await menu(tester, 'Importieren');
    expect(find.text('Aus Dragon Shield oder einer Tabelle'), findsOneWidget);
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Magic ist in den Einstellungen unter „Spiele“ abgewählt.'), findsOneWidget);
    activeGames = Game.values;
    // Abbruch im Dateidialog und in der Übersicht.
    CsvTransfer.pick = () async => null;
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    CsvTransfer.pick = () async => manaBox;
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lib.entries, isEmpty);
    expect(lib.folders, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV schreiben: ManaBox mit der Kennung des Drucks aus den Kartendaten, Dragon Shield mit Ordner',
      (tester) async {
    db.db.execute(
      'INSERT INTO mtg_prints (id, oracle_id, name, name_norm, lang, set_code, set_name, collector_number, '
      "released_at, cardmarket_id, full_art, paper) VALUES ('id-roe','o','Wall of Omens','wall of omens','en','roe',"
      "'Rise of the Eldrazi','53','2010-04-23',1,0,1)",
    );
    final folder = lib.addFolder('Mappe')!;
    lib.add(magic('Wall of Omens', 'ROE', '53', 1), quantity: 2, folderId: folder.id, condition: 'EX', foil: true, buyPrice: 1.5);
    lib.add(const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend', setCode: 'LOB-EN005'));
    final dir = Directory.systemTemp.createTempSync('csv');
    CsvTransfer.tempDir = () async => dir;
    addTearDown(() => CsvTransfer.tempDir = () async => dir);
    File? shared;
    CsvTransfer.share = (file) async => shared = file;
    await open(tester);
    await menu(tester, 'Exportieren');
    await tester.tap(find.text('Für ManaBox'));
    await tester.pumpAndSettle();
    expect(shared!.path, endsWith('.csv'));
    expect(shared!.path, contains('Deckfux-ManaBox-'));
    final manaBoxLines = shared!.readAsStringSync().split('\r\n');
    expect(manaBoxLines, hasLength(2), reason: 'Kopfzeile und die Magic-Karte');
    expect(manaBoxLines[1], 'Wall of Omens,ROE,Set ROE,53,foil,2,id-roe,1.50,excellent,en,EUR');
    await menu(tester, 'Exportieren');
    await tester.tap(find.text('Für Dragon Shield'));
    await tester.pumpAndSettle();
    final lines = shared!.readAsStringSync().split('\r\n');
    expect(lines[0], '"sep=,"');
    expect(lines.where((l) => l.startsWith('Mappe,2,0,Wall of Omens,ROE,')), hasLength(1));
    expect(lines.where((l) => l.startsWith('Deckfux,1,0,Dark Magician,LOB,Legend,LOB-EN005,')), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Englisch: Blätter und Übersicht folgen der Sprache der Oberfläche', (tester) async {
    appLanguage = AppLanguage.en;
    CsvTransfer.pick = () async => manaBox;
    await open(tester);
    await menu(tester, 'Import');
    expect(find.text('Paste card list'), findsOneWidget);
    await tester.tap(find.text('Open CSV file'));
    await tester.pumpAndSettle();
    expect(find.text('File from ManaBox'), findsOneWidget);
    expect(find.text('6 cards found in 2 rows.'), findsOneWidget);
    expect(find.text('1 row not found:'), findsOneWidget);
    expect(find.text('Line 4: Gibt es nicht (XXX)'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('6 cards added.'), findsOneWidget);
    await menu(tester, 'Export');
    expect(find.text('For ManaBox'), findsOneWidget);
    expect(find.text('Exports what is shown right now: 2 entries.'), findsOneWidget);
  });
}
