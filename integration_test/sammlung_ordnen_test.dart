// Sichttest für die Ordner und das Filterblatt der Bibliothek: eine kleine
// Sammlung aus Magic und Yu-Gi-Oh, zwei Ordner. An jeder Station wartet der
// Test, damit von außen ein Bildschirmfoto gemacht werden kann (iOS-Simulator:
// `xcrun simctl io <gerät> screenshot`, Android-Emulator:
// `adb exec-out screencap -p`). Bilder und die Farben der Magic-Karten holt
// die App dabei wie im Alltag aus dem Netz: Das Gerät braucht Netz.
//
//   flutter test integration_test/sammlung_ordnen_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

const _scryfall = 'https://cards.scryfall.io/small/front';

/// Magic: Name, Set, Kürzel, Nummer, Seltenheit, Bild, Preis, Anzahl, Ordner.
const _magic = [
  ('Goblin Guide', 'Zendikar', 'ZEN', '126', 'Rare', '3/c/3c0f5411-1940-410f-96ce-6f92513f753a', 4.20, 4, 'Kiste 1'),
  ('Eidolon of the Great Revel', 'Journey into Nyx', 'JOU', '94', 'Rare', '1/8/183ef738-0559-49ca-85b4-e6836521f203', 12.80, 2, 'Kiste 1'),
  ('Sacred Foundry', 'Guilds of Ravnica', 'GRN', '254', 'Rare', 'a/7/a7758cc6-4e18-48a5-8720-5f42b5cd9d31', 14.50, 1, 'Tauschmappe'),
  ('Lightning Bolt', 'Magic 2011', 'M11', '149', 'Common', '7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f', 1.10, 4, 'Kiste 1'),
  ('Boros Charm', 'Gatecrash', 'GTC', '148', 'Uncommon', 'e/0/e0d8c9f6-cbbd-4694-b100-01cfb81036cc', 2.40, 3, null),
  ('Path to Exile', 'Conflux', 'CON', '15', 'Uncommon', 'c/b/cba7cf86-a9e7-4022-bb46-d9b0f136f3ca', 3.10, 2, 'Tauschmappe'),
  ('Inspiring Vantage', 'Kaladesh', 'KLD', '246', 'Rare', '8/5/85df6b6a-2dcf-4828-a4a8-e07d52e1fddd', 6.90, 2, null),
  ('Smash to Smithereens', 'Shadowmoor', 'SHM', '107', 'Common', '6/5/655c489f-bffb-45a4-8e7c-2d1a35220197', 0.35, 3, null),
  ('Mountain', 'Zendikar', 'ZEN', '242', 'Common', '8/5/85177bd7-6c50-48da-b692-ae5fe7bd357c', 0.15, 12, null),
];

/// Yu-Gi-Oh: Name, Set, Druckcode, Passcode fürs Bild, Seltenheit von Hand,
/// Preis, Anzahl, Ordner.
const _ygo = [
  ('Blue-Eyes White Dragon', 'Legend of Blue Eyes White Dragon', 'LOB-EN001', 89631139, 'Ultra Rare', 38.00, 1, 'Tauschmappe'),
  ('Ash Blossom & Joyous Spring', 'Maximum Crisis', 'MACR-EN036', 14558128, 'Secret Rare', 7.50, 3, 'Kiste 1'),
  ('Infinite Impermanence', 'Flames of Destruction', 'FLOD-EN077', 10045474, null, 5.20, 2, null),
  ('Called by the Grave', 'Flames of Destruction', 'FLOD-EN065', 24224830, 'Common', 0.60, 2, null),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Ordner und Filterblatt', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/sammlung_ordnen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    // Der Hinweis auf fehlende Kartendaten gehört nicht ins Bild.
    db.setMeta('data_hint_dismissed', '1');
    // Die Preise dieses Tests sollen stehen bleiben: Für die App gelten die
    // Dateien von Cardmarket als eben geprüft, sie lädt keine echten nach.
    final now = DateTime.now().toIso8601String();
    for (final game in Game.values) {
      for (final file in ['prices', 'singles', 'sealed']) {
        db.setMeta('cm_${file}_${game.cardmarketId}_created', now);
      }
      db.setMeta('cm_prices_${game.cardmarketId}_checked', now);
    }

    // Preise wie aus der Preisdatei, damit Wert und Wertfilter etwas zeigen.
    void price(int id, Game game, double trend) => db.db.execute(
          'INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
          [id, game.cardmarketId, trend, game == Game.magic ? trend * 2.5 : null],
        );
    final lib = ScanSession(db);
    final box = lib.addFolder(tr('Kiste 1', 'Box 1'))!;
    final binder = lib.addFolder(tr('Tauschmappe', 'Trade binder'))!;
    int? folder(String? name) => name == null ? null : (name == 'Kiste 1' ? box.id : binder.id);
    var id = 1000;
    for (final (name, set, code, number, rarity, image, trend, quantity, where) in _magic) {
      price(++id, Game.magic, trend);
      final e = lib.add(
        CardCandidate(
          game: Game.magic,
          name: name,
          setName: set,
          setCode: code,
          collectorNumber: number,
          variant: rarity,
          cardmarketId: id,
          imageUrl: '$_scryfall/$image.jpg',
        ),
        quantity: quantity,
      );
      if (name == 'Sacred Foundry') {
        e.foil = true;
        lib.update(e);
      }
      if (name == 'Boros Charm') {
        e
          ..condition = 'EX'
          ..language = 'DE';
        lib.update(e);
      }
      lib.moveToFolder([e], folder(where));
    }
    for (final (name, set, code, passcode, rarity, trend, quantity, where) in _ygo) {
      price(++id, Game.yugioh, trend);
      final e = lib.add(
        CardCandidate(
          game: Game.yugioh,
          name: name,
          setName: set,
          setCode: code,
          cardmarketId: id,
          imageUrl: 'https://images.ygoprodeck.com/images/cards_small/$passcode.jpg',
        ),
        quantity: quantity,
      );
      if (rarity != null) {
        e.rarity = rarity;
        lib.update(e);
      }
      lib.moveToFolder([e], folder(where));
    }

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
        // Sagt, was über dem Ziel liegt, statt nur „No element“.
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

    Future<void> schliessen() => tap(find.byTooltip(tr('Schließen', 'Close')));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek', seconds: 6);

    // Filterblatt: oben das Spiel, darunter Wert, Set, Seltenheit und, sobald
    // ein Spiel gewählt ist, dessen Eigenschaften mit der Farbe.
    await tap(find.byKey(const ValueKey('filter-knopf')));
    await station('filterblatt', seconds: 6);
    await tap(find.byKey(const ValueKey('filter-spiel-magic')));
    await tap(find.byTooltip(tr('Rot', 'Red')));
    await station('filterblatt-gewaehlt');
    // Wert, Set und Seltenheit stehen unter den Eigenschaften der Karte.
    await tester.ensureVisible(find.text(tr('ab 5 €', '€5 and up')));
    await ruhe();
    await tap(find.text(tr('ab 5 €', '€5 and up')));
    await station('filterblatt-unten');
    await schliessen();
    await station('bibliothek-gefiltert');

    // Einen Filter am Chip wegnehmen, dann alles zurück.
    await tap(find.byTooltip(tr('Filter entfernen', 'Remove filter')));
    await station('bibliothek-ein-filter', seconds: 3);
    await tap(find.byKey(const ValueKey('aktiv-zuruecksetzen')));

    // Ordner: Liste, dann ein Ordner als Filter.
    await tap(find.byKey(const ValueKey('ordner-chip')));
    await station('ordner');
    await tap(find.text(box.name));
    await station('bibliothek-ordner');

    // Die Karte nennt ihren Ort; von dort lässt sie sich verschieben.
    await tap(find.text('Goblin Guide'));
    await station('karte', seconds: 5);
    await tester.ensureVisible(find.text(tr('Zustand', 'Condition')));
    await ruhe();
    await station('karte-ordner-zeile', seconds: 3);
    await tap(find.text(tr('Ordner', 'Folder')));
    await station('in-ordner-legen');
    await schliessen();
    await schliessen();

    // Alles Angezeigte auf einmal in einen Ordner legen.
    await tap(find.byKey(const ValueKey('ordner-chip')));
    await tap(find.text(tr('Ohne Ordner', 'No folder')));
    await station('bibliothek-ohne-ordner', seconds: 3);
    await tap(find.byIcon(Icons.adaptive.more));
    await station('menue', seconds: 3);
    await tap(find.text(tr('In Ordner legen', 'Move to folder')));
    await station('auswahl-in-ordner', seconds: 3);
    await tap(find.text(binder.name));
    await station('auswahl-verschoben', seconds: 3);

    expect(lib.folders.length, 2);
    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
