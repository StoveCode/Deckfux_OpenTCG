// Bibliothek: Importieren und Exportieren über das Menü, mit CSV-Dateien
// aus anderen Apps und eingefügten Kartenlisten.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/import_export.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Liefert feste Versionen statt im Netz zu suchen.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  final Map<String, List<CardCandidate>> known = {};

  /// Was die Suche auf Deutsch liefert, wo es anders ist als [known].
  final Map<String, List<CardCandidate>> knownGerman = {};
  final List<(Game, String)> asked = [];

  /// Je Suche: (maxVersions, language).
  final List<(int?, String?)> options = [];

  /// Hält jede Suche an, bis der Test ihn erfüllt.
  Completer<void>? hold;

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async {
    asked.add((game, name));
    options.add((maxVersions, language));
    await hold?.future;
    final hits = (language == 'DE' ? knownGerman[name] : null) ?? known[name] ?? const <CardCandidate>[];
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

  // Die CSV-Suche hält den Bildschirm an. Die Frage ans Gerät bliebe im Test
  // ohne Antwort hängen: Hier antwortet ein Gerät, das nichts weiß.
  const device = MethodChannel('tcg_collector/wach');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async => null);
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(device, null);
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
    expect(find.text('Exportiert wird, was gerade angezeigt wird: 1 Karte.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Exportieren: Die Beispiele zeigen eine Karte des Spiels, das exportiert wird', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var withMagic = false;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showExportSheet(context, count: 3, hasMagic: withMagic),
          child: const Text('los'),
        ),
      ),
    ));
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    expect(find.text('3 Ash Blossom & Joyous Spring'), findsOneWidget);
    expect(find.text('3 Ash Blossom & Joyous Spring (MACR)'), findsOneWidget);
    expect(find.text('3 Ash Blossom & Joyous Spring (Maximum Crisis), für die Wants'), findsOneWidget);
    expect(find.textContaining('Wall of Omens'), findsNothing);
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();
    // Mit Magic-Karten bleibt es bei Magic.
    withMagic = true;
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    expect(find.text('2 Wall of Omens (ROE)'), findsOneWidget);
    expect(find.textContaining('Ash Blossom'), findsNothing);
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
    expect(find.text('Row 4: Gibt es nicht (XXX)'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('6 cards added.'), findsOneWidget);
    await menu(tester, 'Export');
    expect(find.text('For ManaBox'), findsOneWidget);
    expect(find.text('Exports what is shown right now: 6 cards.'), findsOneWidget);
  });

  /// Fügt [text] über „Kartenliste einfügen“ ein.
  Future<void> paste(WidgetTester tester, String text) async {
    await menu(tester, 'Importieren');
    await tester.tap(find.text('Kartenliste einfügen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), text);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
  }

  /// Fängt ab, was die App in die Zwischenablage legt.
  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return copied;
  }

  testWidgets('Kartenliste einfügen: Die Meldung zählt Karten, nicht Zeilen', (tester) async {
    await open(tester);
    await paste(tester, '2 Wall of Omens\n1 Lightning Bolt');
    expect(find.text('3 Karten hinzugefügt.'), findsOneWidget, reason: 'zwei Zeilen, drei Karten');
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await paste(tester, 'Lightning Bolt');
    expect(find.text('1 Karte hinzugefügt.'), findsOneWidget);
    expect(lib.entries.firstWhere((e) => e.card.name == 'Lightning Bolt').quantity, 2);
  });

  testWidgets('Kartenliste einfügen: Fehlt eine Zeile, kommt vor dem Übernehmen die Übersicht', (tester) async {
    await open(tester);
    await paste(tester, '2 Wall of Omens\nGibt es nicht');
    expect(find.text('2 Karten gefunden, 1 Zeile nicht gefunden'), findsOneWidget);
    expect(find.text('Gibt es nicht'), findsOneWidget);
    expect(lib.entries, isEmpty, reason: 'vor der Bestätigung kommt nichts in die Bibliothek');
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lib.entries, isEmpty);
    await paste(tester, '2 Wall of Omens\nGibt es nicht');
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.quantity, 2);
    expect(find.text('2 Karten hinzugefügt.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kartenliste einfügen: Rückgängig nimmt genau die eingefügten Karten wieder heraus', (tester) async {
    lib.add(magic('Lightning Bolt', 'M11', '149', 20));
    await open(tester);
    await paste(tester, '2 Lightning Bolt\n1 Plains');
    expect(lib.entries.firstWhere((e) => e.card.name == 'Lightning Bolt').quantity, 3);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.card.name, 'Lightning Bolt');
    expect(lib.entries.single.quantity, 1, reason: 'was vorher da war, bleibt');
  });

  testWidgets('Kartenliste einfügen: Ein Set in Klammern legt die Version fest, ein fremdes Set ändert nichts',
      (tester) async {
    await open(tester);
    await paste(tester, '2 Wall of Omens (ROE)\n1 Wall of Omens (Set EMA)\n1 Plains (XYZ)\n1 Lightning Bolt');
    expect(find.text('5 Karten hinzugefügt.'), findsOneWidget);
    final roe = lib.entries.firstWhere((e) => e.card.setCode == 'ROE');
    expect((roe.quantity, roe.versionOpen), (2, false), reason: 'Set-Kürzel wie im Export „Mit Set-Kürzel“');
    final ema = lib.entries.firstWhere((e) => e.card.setCode == 'EMA');
    expect((ema.quantity, ema.versionOpen), (1, false), reason: 'Set-Name wie im Export „Cardmarket-Format“');
    final plains = lib.entries.firstWhere((e) => e.card.name == 'Plains');
    expect((plains.versionOpen, plains.alternatives.length), (true, 2), reason: 'wie ohne Klammer');
    // Nennt die Zeile ein Set, kommt jeder Druck der Karte in Frage.
    expect(lookup.options.map((o) => o.$1), [100000, 100000, 100000, null]);
  });

  testWidgets('Kartenliste einfügen: Die gemerkte Version bleibt, wenn sie im Set in Klammern liegt', (tester) async {
    final plains = lookup.known['Plains']!;
    // „Welche Version ist es?“ mit ZEN 231 beantwortet: Die App merkt sich
    // die Wahl, der Eintrag ist bestätigt.
    lib.chooseVersion(lib.add(plains.first, alternatives: plains, versionOpen: true), plains.last);
    await open(tester);
    await paste(tester, '2 Plains (ZEN)');
    expect(find.text('2 Karten hinzugefügt.'), findsOneWidget);
    final entry = lib.entries.single;
    expect((entry.card.collectorNumber, entry.quantity, entry.versionOpen), ('231', 3, false),
        reason: 'zum Eintrag ZEN 231, nicht ZEN 230 als neuer Eintrag daneben');
  });

  testWidgets('Kartenliste einfügen: Das Beispiel passt zum Spiel, eine leere Zwischenablage meldet sich',
      (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': ' '};
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('Kartenliste einfügen'));
    await tester.pumpAndSettle();
    expect(find.text('Eine Karte pro Zeile, zum Beispiel\n2 Wall of Omens\n1 Plains (ZEN)'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Yu-Gi-Oh')));
    await tester.pumpAndSettle();
    expect(find.text('Eine Karte pro Zeile, zum Beispiel\n3 Ash Blossom & Joyous Spring'), findsOneWidget);
    await tester.tap(find.text('Aus der Zwischenablage einfügen'));
    await tester.pumpAndSettle();
    expect(find.text('In der Zwischenablage steht kein Text.'), findsOneWidget);
    expect(find.text('Kartenliste einfügen'), findsOneWidget, reason: 'das Fenster bleibt offen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV: Die Übersicht sagt, was schon in der Bibliothek liegt und noch einmal dazukommt', (tester) async {
    lib.add(magic('Wall of Omens', 'ROE', '53', 1), quantity: 2, condition: 'EX', language: 'EN');
    CsvTransfer.pick = () async => manaBox;
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('2 davon liegen schon in der Bibliothek und kommen noch einmal dazu.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV: Rückgängig nimmt die eingelesenen Karten wieder heraus', (tester) async {
    lib.add(magic('Lightning Bolt', 'M11', '149', 20));
    CsvTransfer.pick = () async => manaBox;
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(lib.entries, hasLength(3));
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.card.name, 'Lightning Bolt');
    expect(lib.entries.single.quantity, 1);
  });

  /// Eine Tabelle aus Dragon Shield mit einer deutschen, als Foil
  /// eingetragenen Yu-Gi-Oh-Karte.
  const dragonShieldYugioh = '"sep=,"\n'
      'Folder Name,Quantity,Trade Quantity,Card Name,Set Code,Set Name,Card Number,Condition,Printing,Language,'
      'Price Bought,Date Bought\n'
      'Mappe 1,1,0,Dark Magician,LOB,Legend of Blue Eyes White Dragon,LOB-DE005,NearMint,Foil,German,,\n';

  CardCandidate magician(String code) => CardCandidate(
        game: Game.yugioh,
        name: 'Dark Magician',
        setName: 'Legend of Blue Eyes White Dragon',
        setCode: code,
        cardmarketId: 5,
      );

  testWidgets('CSV mit Yu-Gi-Oh: Eine deutsche Karte kommt mit deutschem Druckcode', (tester) async {
    activeGames = const [Game.yugioh];
    lookup.known['Dark Magician'] = [magician('LOB-EN005')];
    lookup.knownGerman['Dark Magician'] = [magician('LOB-DE005')];
    CsvTransfer.pick = () async => dragonShieldYugioh;
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(lookup.options.single.$2, 'DE');
    final entry = lib.entries.single;
    expect((entry.card.setCode, entry.language), ('LOB-DE005', 'DE'));
  });

  testWidgets('CSV mit Yu-Gi-Oh: Foil aus der Datei bleibt weg, die App führt es dort nicht', (tester) async {
    activeGames = const [Game.yugioh];
    lookup.known['Dark Magician'] = [magician('LOB-EN005')];
    CsvTransfer.pick = () async => dragonShieldYugioh;
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.foil, isFalse);
  });

  testWidgets('CSV: Die Suche lässt sich abbrechen, hält den Bildschirm an und startet keinen zweiten Import',
      (tester) async {
    CsvTransfer.pick = () async => manaBox;
    lookup.hold = Completer<void>();
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    // Die Fortschrittszeile dreht sich: kein pumpAndSettle, solange sie steht.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Suche 1 von 3: Wall of Omens'), findsOneWidget);
    expect(KeepAwake.active, isTrue);
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final entry = tester.widget<PopupMenuItem<String>>(
      find.ancestor(of: find.text('Importieren'), matching: find.byType(PopupMenuItem<String>)),
    );
    expect(entry.enabled, isFalse);
    await tester.tapAt(const Offset(20, 800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Abbrechen'));
    await tester.pump();
    lookup.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Suche 1 von 3'), findsNothing);
    expect(find.text('Datei aus ManaBox'), findsNothing, reason: 'nach dem Abbruch keine Übersicht');
    expect(lookup.asked, hasLength(1), reason: 'keine weitere Zeile gesucht');
    expect(lib.entries, isEmpty);
    expect(lib.folders, isEmpty);
    expect(KeepAwake.active, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV: Abbrechen während der letzten Zeile öffnet keine Übersicht', (tester) async {
    // Kopfzeile und eine Zeile: Die einzige Zeile ist zugleich die letzte.
    CsvTransfer.pick = () async => '${manaBox.split('\n').take(2).join('\n')}\n';
    lookup.hold = Completer<void>();
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Suche 1 von 1: Wall of Omens'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pump();
    lookup.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Suche 1 von 1'), findsNothing);
    expect(find.text('Datei aus ManaBox'), findsNothing, reason: 'nach dem Abbruch keine Übersicht');
    expect(lib.entries, isEmpty);
    expect(lib.folders, isEmpty);
    expect(KeepAwake.active, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CSV: Eine Sicherung oder geteilte Sammlung sagt, wo sie hingehört', (tester) async {
    await open(tester);
    CsvTransfer.pick = () async => lib.exportBackup();
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(
      find.text('Das ist eine Deckfux-Sicherung. Sie wird in den Einstellungen über „Sicherung importieren“ importiert.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    CsvTransfer.pick = () async =>
        SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 1), entries: const []).toHtml();
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Das ist eine geteilte Sammlung. Öffne sie über „Geteilte Sammlung öffnen“.'), findsOneWidget);
  });

  testWidgets('CSV: Eine Datei nur mit Wunschlisten sagt das statt „keine Karte“', (tester) async {
    CsvTransfer.pick = () async => 'Binder Name,Binder Type,Name,Set code,Set name,Collector number,Foil,Rarity,'
        'Quantity,ManaBox ID,Scryfall ID,Purchase price,Misprint,Altered,Condition,Language,Purchase price currency\n'
        'Wünsche,list,Wall of Omens,ROE,Rise of the Eldrazi,53,normal,uncommon,2,1,id-1,0.0,false,false,near_mint,en,EUR\n'
        'Wünsche,list,Plains,ZEN,Zendikar,,normal,common,4,2,id-2,0.0,false,false,near_mint,en,EUR\n';
    await open(tester);
    await menu(tester, 'Importieren');
    await tester.tap(find.text('CSV-Datei öffnen'));
    await tester.pumpAndSettle();
    expect(find.text('Die Datei enthält nur Wunschlisten (2 Zeilen). Sie bleiben draußen.'), findsOneWidget);
  });

  testWidgets('Exportieren: Proxys bleiben auch beim Kopieren draußen und zählen nicht mit', (tester) async {
    final copied = clipboard(tester);
    lib.add(magic('Wall of Omens', 'ROE', '53', 1), quantity: 2);
    lib.markProxy(lib.add(magic('Lightning Bolt', 'M11', '149', 20)), true);
    await open(tester);
    await menu(tester, 'Exportieren');
    // Das Blatt sagt, warum es weniger Karten nennt als die Liste.
    expect(find.text('Exportiert wird, was gerade angezeigt wird: 2 Karten, ohne 1 Proxy.'), findsOneWidget);
    await tester.tap(find.text('Nur Namen'));
    await tester.pumpAndSettle();
    expect(copied.single, '2 Wall of Omens');
    expect(find.text('2 Karten kopiert.'), findsOneWidget);
  });

  testWidgets('Exportieren: Ohne etwas zum Exportieren antwortet die App gleich, ohne Blatt', (tester) async {
    await open(tester);
    await menu(tester, 'Exportieren');
    expect(find.text('Es gibt nichts zu exportieren.'), findsOneWidget);
    expect(find.text('Nur Namen'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    lib.markProxy(lib.add(magic('Lightning Bolt', 'M11', '149', 20)), true);
    await tester.pumpAndSettle();
    await menu(tester, 'Exportieren');
    expect(find.text('Proxys werden nicht exportiert.'), findsOneWidget);
    expect(find.text('Nur Namen'), findsNothing);
  });

  testWidgets('Exportieren im Cardmarket-Format fragt wie beim Deck nach Spiel und Block zu 150 Zeilen',
      (tester) async {
    final copied = clipboard(tester);
    lib.bulk(() {
      for (var i = 0; i < 151; i++) {
        lib.add(magic('Karte $i', 'S$i', '1', 100 + i));
      }
    });
    lib.add(magician('LOB-EN005'));
    await open(tester);
    await menu(tester, 'Exportieren');
    await tester.tap(find.text('Cardmarket-Format'));
    await tester.pumpAndSettle();
    expect(find.text('Für welches Spiel?'), findsOneWidget);
    await tester.tap(find.text('Magic (151 Karten)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block 1 von 2 (bis zu 150 Zeilen)'));
    await tester.pumpAndSettle();
    expect(copied.single.split('\n'), hasLength(150));
    expect(copied.single, isNot(contains('Dark Magician')));
    expect(find.text('150 Karten kopiert.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await menu(tester, 'Exportieren');
    await tester.tap(find.text('Cardmarket-Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yu-Gi-Oh (1 Karte)'));
    await tester.pumpAndSettle();
    expect(copied.last, '1 Dark Magician (Legend of Blue Eyes White Dragon)');
    expect(find.text('1 Karte kopiert.'), findsOneWidget);
  });
}
