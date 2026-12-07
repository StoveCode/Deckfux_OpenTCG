// Sichttest für „Importieren“ und „Exportieren“ in der Bibliothek: eine
// CSV-Datei im Aufbau von ManaBox kommt in die Bibliothek, danach geht die
// Bibliothek als CSV-Datei hinaus. Den Dateidialog ersetzt der Test durch
// den Text der Datei; das Teilen am Ende ist das echte des Geräts. An jeder
// Station wartet der Test, damit von außen ein Bildschirmfoto gemacht werden
// kann. Kartenbilder holt die App aus dem Netz.
//
//   flutter test integration_test/csv_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/import_export.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Drucke, wie sie nach dem Laden der Kartendaten auf dem Gerät liegen:
/// Kennung bei Scryfall, Name, Kürzel, Set, Nummer, Seltenheit, Preis.
const _prints = [
  ('3c0f5411-1940-410f-96ce-6f92513f753a', 'Goblin Guide', 'zen', 'Zendikar', '126', 'rare', 4.20),
  ('7673784e-db4b-43a1-8d55-1bb9fc1e284f', 'Lightning Bolt', 'm11', 'Magic 2011', '149', 'common', 1.10),
  ('e0d8c9f6-cbbd-4694-b100-01cfb81036cc', 'Boros Charm', 'gtc', 'Gatecrash', '148', 'uncommon', 2.40),
  ('a7758cc6-4e18-48a5-8720-5f42b5cd9d31', 'Sacred Foundry', 'grn', 'Guilds of Ravnica', '254', 'rare', 14.50),
  ('cba7cf86-a9e7-4022-bb46-d9b0f136f3ca', 'Path to Exile', 'con', 'Conflux', '15', 'uncommon', 3.10),
  ('00000000-0000-4000-8000-000000000001', 'Path to Exile', 'mma', 'Modern Masters', '25', 'uncommon', 2.20),
  ('85177bd7-6c50-48da-b692-ae5fe7bd357c', 'Mountain', 'zen', 'Zendikar', '242', 'common', 0.15),
];

const _head = 'Binder Name,Binder Type,Name,Set code,Set name,Collector number,Foil,Rarity,Quantity,ManaBox ID,'
    'Scryfall ID,Purchase price,Misprint,Altered,Condition,Language,Purchase price currency';

/// Eine Datei, wie ManaBox sie für die ganze Sammlung schreibt.
const _datei = '$_head\n'
    'Burn,binder,Goblin Guide,ZEN,Zendikar,126,normal,rare,4,101,3c0f5411-1940-410f-96ce-6f92513f753a,3.50,false,false,near_mint,en,EUR\n'
    'Burn,binder,Lightning Bolt,M11,Magic 2011,149,foil,common,4,102,7673784e-db4b-43a1-8d55-1bb9fc1e284f,0.90,false,false,excellent,en,EUR\n'
    'Burn,binder,Boros Charm,GTC,Gatecrash,148,normal,uncommon,3,103,e0d8c9f6-cbbd-4694-b100-01cfb81036cc,0.0,false,false,near_mint,de,EUR\n'
    'Tausch,binder,Sacred Foundry,GRN,Guilds of Ravnica,254,normal,rare,1,104,a7758cc6-4e18-48a5-8720-5f42b5cd9d31,12.00,false,false,light_played,en,EUR\n'
    'Tausch,binder,Path to Exile,,,,normal,uncommon,2,105,,0.0,false,false,near_mint,en,EUR\n'
    'Tausch,binder,Mountain,ZEN,Zendikar,242,normal,common,12,106,85177bd7-6c50-48da-b692-ae5fe7bd357c,0.0,false,false,good,en,EUR\n'
    'Tausch,binder,Fuchs im Kartenhaus,XXX,Nirgendwo,1,normal,common,1,107,,0.0,false,false,near_mint,en,EUR\n'
    'Wunschliste,list,Black Lotus,LEA,Limited Edition Alpha,232,normal,rare,1,108,,0.0,false,false,near_mint,en,EUR\n';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('CSV importieren und exportieren', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/csv_test.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('data_hint_dismissed', '1');
    // Für die App gelten Preisdateien und Kartendaten als eben geprüft: Sie
    // lädt nichts nach, und die Suche läuft über die Drucke unten.
    final now = DateTime.now().toIso8601String();
    for (final game in Game.values) {
      for (final file in ['prices', 'singles', 'sealed']) {
        db.setMeta('cm_${file}_${game.cardmarketId}_created', now);
      }
      db.setMeta('cm_prices_${game.cardmarketId}_checked', now);
    }
    db.setMeta('cards_magic_at', now);
    db.setMeta('cards_magic_checked', now);
    var product = 2000;
    for (final (id, name, set, setName, number, rarity, trend) in _prints) {
      product++;
      db.db.execute(
        'INSERT INTO mtg_prints (id, oracle_id, name, name_norm, lang, set_code, set_name, collector_number, '
        "released_at, cardmarket_id, full_art, paper, rarity) VALUES (?,?,?,?,'en',?,?,?,'2010-01-01',?,0,1,?)",
        [id, 'o-${normName(name)}', name, normName(name), set, setName, number, product, rarity],
      );
      db.db.execute(
        'INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
        [product, Game.magic.cardmarketId, trend, trend * 2.5],
      );
    }
    // Schon vorhanden: zwei Goblin Guide. Die vier aus der Datei liegen
    // danach im Ordner „Burn“, getrennt von diesen.
    ScanSession(db).add(
      const CardCandidate(
        game: Game.magic,
        name: 'Goblin Guide',
        setName: 'Zendikar',
        setCode: 'ZEN',
        collectorNumber: '126',
        variant: 'Rare',
        cardmarketId: 2001,
        imageUrl: 'https://cards.scryfall.io/small/front/3/c/3c0f5411-1940-410f-96ce-6f92513f753a.jpg',
      ),
      quantity: 2,
    );

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> ruhe([int steps = 6]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      final ziel = finder.hitTestable();
      if (ziel.evaluate().isEmpty) {
        for (final e in finder.evaluate()) {
          final box = e.renderObject! as RenderBox;
          final mitte = box.localToGlobal(box.size.center(Offset.zero));
          final treffer = HitTestResult();
          tester.binding.hitTestInView(treffer, mitte, tester.view.viewId);
          // ignore: avoid_print
          print('NICHT ANTIPPBAR $finder bei $mitte, Größe ${box.size}: '
              '${treffer.path.take(6).map((t) => t.target.runtimeType).join(' > ')}');
        }
      }
      await tester.tap(ziel.first);
      await ruhe();
    }

    CsvTransfer.pick = () async => _datei;
    File? written;
    CsvTransfer.share = (file) async => written = file;

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek-vorher');

    await tap(find.byIcon(Icons.adaptive.more));
    await station('menue', seconds: 3);
    await tap(find.text(tr('Importieren', 'Import')));
    await station('blatt-importieren');
    await tap(find.text(tr('CSV-Datei öffnen', 'Open CSV file')));
    // Die Suche läuft; die Übersicht kommt, sobald jede Zeile nachgeschlagen ist.
    final uebersicht = find.text(tr('Datei aus ManaBox', 'File from ManaBox'));
    for (var i = 0; i < 150 && uebersicht.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await station('uebersicht', seconds: 5);
    await tap(find.text(tr('Hinzufügen', 'Add')));
    await station('bibliothek-nachher', seconds: 6);

    final lib = ScanSession(db);
    expect(lib.entries.fold<int>(0, (s, e) => s + e.quantity), 28);
    expect(lib.folders.map((f) => f.name), ['Burn', 'Tausch']);

    await tap(find.byIcon(Icons.adaptive.more));
    await tap(find.text(tr('Exportieren', 'Export')));
    await station('blatt-exportieren', seconds: 5);
    await tap(find.text(tr('Für ManaBox', 'For ManaBox')));
    await ruhe();
    // ignore: avoid_print
    print('DATEI ${written!.path}\n${written!.readAsStringSync()}');
    expect(written!.readAsStringSync(), contains('3c0f5411-1940-410f-96ce-6f92513f753a'));

    // Zuletzt das echte Teilen des Geräts, mit der Datei für Dragon Shield.
    CsvTransfer.share = null;
    await tap(find.byIcon(Icons.adaptive.more));
    await tap(find.text(tr('Exportieren', 'Export')));
    await tester.tap(find.text(tr('Für Dragon Shield', 'For Dragon Shield')).hitTestable());
    await station('teilen', seconds: 6);

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
