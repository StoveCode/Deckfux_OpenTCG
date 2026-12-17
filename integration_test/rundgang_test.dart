// Rundgang durch die App mit ein paar Beispielkarten, ohne Netz und ohne
// Kamera. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (im iOS-Simulator mit
// `xcrun simctl io <gerät> screenshot`, im Android-Emulator mit
// `adb exec-out screencap -p`). Die Zeilen "STATION" nennen die Uhrzeit.
// Mit --dart-define=SPRACHE=en läuft er auf Englisch und meldet an jeder
// Station Texte, die noch deutsch aussehen (Zeilen "DEUTSCH").
//
//   flutter test integration_test/rundgang_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, String? german, String set, String code, double trend, int id) =>
    CardCandidate(
      game: game,
      name: name,
      germanName: german,
      setName: set,
      setCode: code,
      variant: 'Ultra Rare',
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: trend / 2),
    );

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Sieht ein Text deutsch aus? Umlaute oder typische Wörter.
final _deutsch = RegExp(
    r'[äöüÄÖÜß]|\b(und|oder|nicht|kein|keine|der|die|das|ist|mit|für|von|zu|auf|bei|noch|alle|Alle|Karte|Karten|'
    r'wählen|laden|Fehler|zurück|Zurück|Löschen|Speichern|Abbrechen|Suchen|Seite|Neue|Neues|Wert|fehlen|fehlt|'
    r'Einstellungen|Bibliothek|Handel|Sammlung|Druck|Preis|Zustand|Seltenheit|Sprache|Daten|Sicherung|Versionen|'
    r'wird|kann|bitte|jetzt|nur|hier|dann|wenn|auch|aus|ein|eine|dem|den|des|im|am|um|du|Ja|Nein|Fertig|Weiter|'
    r'Schließen|Teilen|Kopieren|Hell|Dunkel|Verkauf|Einkauf|Stück|Anzahl|Bild|Titel|unbekannt|Gerät|Kamera|Spiel)\b');

/// Kartendaten und Decknamen aus diesem Test, die deutsch sein dürfen.
const _datenDeutsch = [
  'Blauäugiger', 'Dingirsu, der Orcust', 'Mauer der Omen', 'Schwerter zu Pflugscharen', 'Kalliberlade',
  'KALLIBERLADE', 'Drachen', 'Deutsch',
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Rundgang', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/rundgang.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    final lib = ScanSession(db);
    lib.add(card(Game.yugioh, 'Blue-Eyes White Dragon', 'Blauäugiger w. Drache', 'Legend of Blue Eyes White Dragon',
        'LOB-001', 124.5, 1));
    lib.add(card(Game.yugioh, 'Dingirsu, the Orcust of the Evening Star', 'Dingirsu, der Orcust des Abendsterns',
        'Magnificent Maestros', 'MAMS-EN036', 4.29, 2), quantity: 3);
    lib.add(card(Game.magic, 'Wall of Omens', 'Mauer der Omen', 'Rise of the Eldrazi', 'ROE', 0.16, 3), quantity: 2);
    lib.add(card(Game.magic, 'Swords to Plowshares', 'Schwerter zu Pflugscharen', 'Eternal Masters', 'EMA', 1.08, 4));
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    // Dieselbe Karte in einer zweiten Seltenheit: Die Bibliothek zeigt sie als einen Eintrag.
    lib.add(CardCandidate(
      game: Game.yugioh,
      name: 'Dingirsu, the Orcust of the Evening Star',
      germanName: 'Dingirsu, der Orcust des Abendsterns',
      setName: 'Magnificent Maestros',
      setCode: 'MAMS-EN036',
      variant: 'Quarter Century Secret Rare (laut Cardmarket)',
      cardmarketId: 5,
      price: const PriceInfo(trend: 39.9, low: 30),
    ));
    trade.offer(lib.entries.firstWhere((e) => e.card.name == 'Wall of Omens'));
    trade.createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt'), (4, 'Llanowar Elves'), (2, 'Wall of Omens')]);
    trade.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (4, 'Lava Spike')]);
        trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Blue-Eyes White Dragon'), (2, 'Dark Magician')]);
    final edh = trade.createDeck(
      Game.magic,
      'Krenko',
      const [(1, 'Krenko, Mob Boss'), (1, 'Sol Ring'), (1, 'Lightning Bolt'), (30, 'Mountain')],
      format: 'commander',
      bracket: 3,
    );
    trade.setCommanders(edh, ['Krenko, Mob Boss']);

    final gemeldet = <String>{};

    /// Auf Englisch: Texte, die noch deutsch aussehen, einmal je Text melden.
    void deutschSuchen(String name) {
      if (appLanguage != AppLanguage.en) return;
      final texte = <String>{};
      for (final w in tester.allWidgets) {
        if (w is Text) {
          texte.add(w.data ?? w.textSpan?.toPlainText() ?? '');
        } else if (w is RichText) {
          texte.add(w.text.toPlainText());
        } else if (w is Tooltip) {
          texte.add(w.message ?? '');
        } else if (w is Semantics) {
          texte.add(w.properties.label ?? '');
        }
      }
      for (final t in texte) {
        if (!_deutsch.hasMatch(t) || _datenDeutsch.any(t.contains) || !gemeldet.add(t)) continue;
        // ignore: avoid_print
        print('DEUTSCH $name: ${t.replaceAll('\n', ' ')}');
      }
    }

    Future<void> station(String name, {int seconds = 6}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (i == 4) deutschSuchen(name);
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    /// Zurück über den Knopf oben links. tester.pageBack() sucht den Tooltip
    /// „Back“ und findet ihn auf Deutsch nicht.
    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Erster Start: Die App fragt nach der Sprache.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await station('sprache');
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    // Danach nach den Spielen. Der Rundgang zeigt beide.
    await station('spiele');
    await tap(find.byKey(const ValueKey('spiele-beide')));
    await station('scan');
    // Die Rückfrage nach der Version, wie nach einem Yu-Gi-Oh-Scan.
    CardCandidate kalli(String variant, int id, double trend) => CardCandidate(
          game: Game.yugioh,
          name: 'Borreload Liberator Dragon',
          printedName: 'Kalliberlade-Befreierdrache',
          germanName: 'Kalliberlade-Befreierdrache',
          language: 'DE',
          setName: 'Magnificent Maestros',
          setCode: 'MAMS-DE016',
          variant: variant,
          cardmarketId: id,
          price: PriceInfo(trend: trend, low: trend * 0.7),
        );
    showModalBottomSheet<void>(
      context: tester.element(find.byType(NavigationBar)),
      isScrollControlled: true,
      builder: (_) => Theme(
        data: AppTheme.dark,
        child: Builder(
          builder: (context) => Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: ResultSheet(
              result: ScanResult(
                game: Game.yugioh,
                confidence: Confidence.auswahl,
                summary: tr(
                    'Karte und Set stehen fest. Die Seltenheit steht nicht auf der Karte, bitte wählen. '
                        'Auf Deutsch gibt es diesen Druck als Ultra Rare, Starlight Rare.',
                    'Card and set are certain. The rarity is not printed on the card, please choose. '
                        'In German this print exists as Ultra Rare, Starlight Rare.'),
                candidates: [
                  kalli('Ultra Rare', 11, 0.02),
                  kalli('Grand Master Rare', 12, 10.16),
                  kalli('Starlight Rare', 13, 71),
                ],
              ),
              readout: 'KALLIBERLADE-BEFREIERDRACHE · Code 27096833 · MAMS-DE016',
              onOpenCardmarket: (_) {},
              onManualSearch: () {},
            ),
          ),
        ),
      ),
    );
    await station('auswahl');
    Navigator.of(tester.element(find.byType(ResultSheet))).pop();
    await tester.pump(const Duration(milliseconds: 600));
    Future<void> closeDialog() async {
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    await tester.enterText(find.byType(TextField).first, 'wal omens');
    await station('suche-von-hand');
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    // Vom Scan aus öffnet das Zahnrad gleich die Seite „Scan“; zurück geht es
    // zur Übersicht.
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    expect(find.byKey(const ValueKey('scan-akku-sparen')), findsOneWidget);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await station('einstellungen');
    await tap(find.text(tr('Sprache', 'Language')));
    await station('einstellungen-sprache');
    // Wechsel im Betrieb: Titel der offenen Seite und die Leiste darunter
    // ziehen sofort mit, danach zurück zur Sprache des Rundgangs.
    final andere = sprache == 'en' ? 'de' : 'en';
    await tap(find.byKey(ValueKey('sprache-$andere')));
    expect(find.text(tr('Sprache', 'Language')), findsWidgets);
    expect(appLanguage.name, andere);
    await station('sprache-gewechselt', seconds: 2);
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    expect(appLanguage.name, sprache);
    expect(find.text(tr('Sprache', 'Language')), findsWidgets);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Spiele', 'Games')));
    await station('einstellungen-spiele', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Darstellung', 'Appearance')));
    await station('einstellungen-darstellung', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Kartendaten', 'Card data')));
    await station('einstellungen-unten');
    await tap(find.text(tr('Alle Kartendaten laden', 'Download all card data')));
    await station('dialog-laden');
    await closeDialog();
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Scan'));
    await station('einstellungen-scan');
    // Kamera-Schalter, Kartenbilder, Protokoll und Halter stehen weiter unten.
    Future<void> zeige(Finder f) async {
      await tester.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).last);
      await tester.pump(const Duration(milliseconds: 300));
    }

    await zeige(find.text(tr('Kamera in 4K', 'Camera in 4K')));
    await station('einstellungen-scan-kamera', seconds: 4);
    await zeige(find.text(tr('Scan-Protokoll', 'Scan log')));
    await station('einstellungen-scan-unten', seconds: 4);
    await tap(find.text(tr('Scan-Protokoll', 'Scan log')));
    await station('einstellungen-protokoll', seconds: 4);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    // Kartenbilder: Vorgabe „bei Bedarf“, einzelne Sets über die Suche.
    await tap(find.text(tr('Kartenbilder', 'Card images')));
    await station('einstellungen-bilder', seconds: 4);
    if (find.byKey(const ValueKey('bilder-sets-magic')).hitTestable().evaluate().isNotEmpty) {
      await tap(find.byKey(const ValueKey('bilder-sets-magic')));
      await station('einstellungen-bilder-sets', seconds: 4);
      await zurueck();
      await tester.pump(const Duration(milliseconds: 600));
    }
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Über Deckfux', 'About Deckfux')));
    await station('einstellungen-ueber');
    await tap(find.byKey(const ValueKey('datenverkehr')));
    await station('einstellungen-datenverkehr', seconds: 4);
    await zeige(find.text('downloads.s3.cardmarket.com'));
    await station('einstellungen-datenverkehr-mitte', seconds: 4);
    await zeige(find.text('ko-fi.com'));
    await station('einstellungen-datenverkehr-unten', seconds: 4);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Cardmarket-Preise', 'Cardmarket prices')));
    await station('einstellungen-preise', seconds: 4);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    // Seit 1.21.1 heißt die Zeile „Sicherung und Löschen“.
    await tap(find.textContaining(tr('Sicherung', 'Backup')).last);
    await station('einstellungen-sicherung', seconds: 4);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.collections_bookmark_outlined)));
    await station('bibliothek');
    Future<void> closeSheet() async {
      Navigator.of(tester.element(find.byType(SheetBody))).pop();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tap(find.text('Wall of Omens'));
    await station('blatt-magic');
    await closeSheet();
    await tap(find.textContaining('Dingirsu').first);
    await station('gruppe');
    await tap(find.textContaining('MAMS-EN036 · ').first);
    await station('blatt-ygo');
    await closeSheet();
    // Filterblatt, Ordner und Wert der Sammlung.
    await tap(find.byKey(const ValueKey('filter-knopf')));
    await station('filter', seconds: 3);
    await closeSheet();
    await tap(find.text(tr('Ordner', 'Folders')).first);
    await station('ordner', seconds: 3);
    await closeSheet();
    await tap(find.byKey(const ValueKey('wert-oeffnen')));
    await station('wert', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byTooltip(tr('Als Album zeigen', 'Show as album')));
    await station('album');
    await tap(find.byIcon(Icons.adaptive.more).first);
    await station('menue-bibliothek');
    await tap(find.text(tr('Exportieren', 'Export')));
    await station('blatt-exportieren');
    await closeSheet();
    await tap(find.byIcon(Icons.adaptive.more).first);
    await tap(find.text(tr('Importieren', 'Import')));
    await station('blatt-importieren');
    await tap(find.text(tr('Kartenliste einfügen', 'Paste card list')));
    await station('dialog-liste');
    await closeDialog();
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks');
    await tap(find.byTooltip(tr('Neues Deck', 'New deck')));
    await station('neues-deck');
    await tap(find.byTooltip(tr('Abbrechen', 'Cancel')));
    await tap(find.text('Krenko'));
    await station('edh-deck');
    await tap(find.byKey(const ValueKey('kopieren')));
    await station('deck-kopieren');
    await tap(find.byKey(const ValueKey('kopieren')));
    await tap(find.byKey(const ValueKey('bracket')));
    await station('edh-bracket');
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    await tap(find.byKey(const ValueKey('commander')));
    await station('edh-commander');
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byKey(const ValueKey('format')));
    await station('deck-format');
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.dragUntilVisible(find.text('Drachen'), find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Drachen'));
    await station('deck');
    await tap(find.byTooltip(tr('Statistik', 'Statistics')));
    await station('deck-statistik', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byTooltip(tr('Probehand', 'Sample hand')));
    await station('probehand', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.adaptive.more).first);
    await station('deck-menue', seconds: 3);
    Navigator.of(tester.element(find.byType(MenuEntry).first)).pop();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Blue-Eyes White Dragon'));
    await station('deck-blatt');
    await tap(find.text(tr('Version wählen', 'Choose version')));
    await station('deck-version');
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text(tr('Karte suchen', 'Search cards')));
    await station('deck-suche');
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.sell_outlined));
    await station('handel');
    await tap(find.text(tr('Verkaufsvorschlag', 'Selling suggestions')));
    await station('verkaufsvorschlag', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byKey(const ValueKey('alarme-oeffnen')));
    await station('preisalarme', seconds: 3);
    await zurueck();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Wall of Omens'));
    await station('blatt-handel');
    await closeSheet();
    await tap(find.text(tr('Einkauf', 'Purchases')));
    await station('handel-einkauf');
    await tester.enterText(find.byType(TextField).first, 'Lightning');
    await station('handel-suche');
    await tester.enterText(find.byType(TextField).first, '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.collections_bookmark_outlined)));
    await tap(find.byIcon(Icons.adaptive.more).first);
    await tap(find.text(tr('Geteilte Sammlungen', 'Shared collections')));
    await station('geteilte');
    db.db.close();
  });
}
