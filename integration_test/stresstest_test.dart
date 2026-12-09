// Stresstest: alles, was ein Mensch in der App tun könnte, schnell
// hintereinander und durcheinander. Tabs im Takt wechseln, Blätter und Menüs
// auf- und zuschlagen, Knöpfe mehrfach drücken, Texte eingeben, die App in
// den Hintergrund schicken, und am Ende ein Zufallslauf, der wahllos tippt.
// Jeder Fehler, den Flutter meldet (Ausnahmen, Überläufe im Layout), wird
// gesammelt und am Ende mit dem Abschnitt ausgegeben, in dem er auftrat.
//
//   flutter test integration_test/stresstest_test.dart -d <gerät>
//   --dart-define=SCHRITTE=600   Länge des Zufallslaufs (Vorgabe 400)
//   --dart-define=SAAT=7         anderer Zufallslauf (Vorgabe 1)
//   --dart-define=NUR=Scan       nur diese Abschnitte
//
// Der Test legt eine eigene Datenbank an; die Daten der installierten App
// bleiben unberührt. Er lädt keine Kartendaten und öffnet keine Sicherung.
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const int _steps = int.fromEnvironment('SCHRITTE', defaultValue: 400);
const int _seed = int.fromEnvironment('SAAT', defaultValue: 1);

/// Nur diese Abschnitte, durch Komma getrennt (etwa `NUR=Tabs im Takt,Scan`).
const String _only = String.fromEnvironment('NUR');

CardCandidate _card(Game game, String name, String german, String set, String code, double trend, int id,
        {String? variant}) =>
    CardCandidate(
      game: game,
      name: name,
      germanName: german,
      setName: set,
      setCode: code,
      variant: variant,
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: trend * 0.6),
    );

/// Beispieldaten: Bibliothek mit beiden Spielen, Decks, Verkäufe, Einkäufe.
void _fill(AppDb db) {
  final lib = ScanSession(db);
  final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
  var id = 100;
  const magic = [
    ('Lightning Bolt', 'Blitzschlag', 'Magic 2010', 'M10', 1.2),
    ('Llanowar Elves', 'Llanowarelfen', 'Dominaria', 'DOM', 0.3),
    ('Counterspell', 'Gegenzauber', 'Eternal Masters', 'EMA', 1.5),
    ('Swords to Plowshares', 'Schwerter zu Pflugscharen', 'Eternal Masters', 'EMA', 1.1),
    ('Wall of Omens', 'Mauer der Omen', 'Rise of the Eldrazi', 'ROE', 0.2),
    ('Thoughtseize', 'Gedankenfetzen', 'Theros', 'THS', 12.5),
    ('Brainstorm', 'Brainstorm', 'Eternal Masters', 'EMA', 0.8),
    ('Dark Ritual', 'Dunkles Ritual', 'Masters 25', 'A25', 0.4),
    ('Serra Angel', 'Serra-Engel', 'Dominaria', 'DOM', 0.1),
    ('Shivan Dragon', 'Shivandrache', 'Magic 2010', 'M10', 0.5),
    ('Sol Ring', 'Sol-Ring', 'Commander 2021', 'C21', 1.9),
    ('Birds of Paradise', 'Paradiesvögel', 'Magic 2010', 'M10', 6.4),
    ('Path to Exile', 'Weg ins Exil', 'Conflux', 'CON', 2.7),
    ('Ponder', 'Grübeln', 'Magic 2012', 'M12', 0.9),
  ];
  const ygo = [
    ('Blue-Eyes White Dragon', 'Blauäugiger w. Drache', 'Legend of Blue Eyes White Dragon', 'LOB-EN001', 124.5),
    ('Dark Magician', 'Dunkler Magier', 'Legend of Blue Eyes White Dragon', 'LOB-EN005', 18.0),
    ('Ash Blossom & Joyous Spring', 'Aschblüte & Freudiger Frühling', 'Maximum Crisis', 'MACR-EN036', 7.5),
    ('Pot of Greed', 'Topf der Gier', 'Legend of Blue Eyes White Dragon', 'LOB-EN119', 3.2),
    ('Raigeki', 'Raigeki', 'Legend of Blue Eyes White Dragon', 'LOB-EN053', 9.9),
    ('Effect Veiler', 'Effektverschleierer', 'Duelist Revolution', 'DREV-EN036', 1.4),
    ('Infinite Impermanence', 'Unendliche Vergänglichkeit', 'Flames of Destruction', 'FLOD-EN077', 4.4),
    ('Called by the Grave', 'Vom Grab gerufen', 'Flames of Destruction', 'FLOD-EN065', 0.9),
    ('Monster Reborn', 'Monster-Wiedergeburt', 'Legend of Blue Eyes White Dragon', 'LOB-EN118', 2.1),
    ('Kuriboh', 'Kuriboh', 'Metal Raiders', 'MRD-EN071', 0.6),
  ];
  for (final (i, (n, g, s, c, p)) in magic.indexed) {
    lib.add(_card(Game.magic, n, g, s, c, p, id++), quantity: 1 + i % 4);
  }
  for (final (i, (n, g, s, c, p)) in ygo.indexed) {
    lib.add(_card(Game.yugioh, n, g, s, c, p, id++), quantity: 1 + i % 3);
  }
  // Dieselbe Karte in zwei Drucken: In der Bibliothek ein Eintrag mit Gruppe.
  lib.add(_card(Game.yugioh, 'Dark Magician', 'Dunkler Magier', 'Legendary Collection', 'LCYW-EN001', 4.0, id++));
  lib.add(_card(Game.magic, 'Lightning Bolt', 'Blitzschlag', 'Masters 25', 'A25', 2.2, id++), quantity: 2);
  trade.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (4, 'Lava Spike'), (2, 'Shivan Dragon')]);
  trade.createDeck(Game.magic, 'Elfen', const [(4, 'Llanowar Elves'), (4, 'Birds of Paradise'), (2, 'Sol Ring')]);
  trade.createDeck(Game.magic, 'Kontrolle', const [(4, 'Counterspell'), (4, 'Brainstorm'), (4, 'Ponder')]);
  trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Blue-Eyes White Dragon'), (2, 'Dark Magician')]);
  trade.createDeck(Game.yugioh, 'Hand-Traps', const [(3, 'Ash Blossom & Joyous Spring'), (3, 'Effect Veiler')]);
  final entries = lib.entries.toList();
  for (final e in entries.take(8)) {
    trade.offer(e);
  }
  final statuses = [for (final (s, _) in saleStatuses) s];
  for (final (i, s) in trade.sales.toList().indexed) {
    trade.setStatus(s, statuses[i % statuses.length]);
  }
  for (final (i, (n, g, s, c, p)) in magic.indexed.where((x) => x.$1 < 5)) {
    trade.planPurchase(_card(Game.magic, n, g, s, c, p, 500 + i), quantity: 1 + i % 2, price: p);
  }
  final pstat = [for (final (s, _) in purchaseStatuses) s];
  for (final (i, p) in trade.purchases.toList().indexed) {
    trade.setStatus(p, pstat[i % (pstat.length - 1)]);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Stresstest', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/stresstest.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    db.setMeta('app_language', 'de');
    _fill(db);

    // Fehler sammeln statt beim ersten abzubrechen.
    var where = 'Start';
    final problems = <String>[];
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString().split('\n').first;
      final at = details.stack.toString().split('\n').where((l) => l.contains('package:tcg_collector')).take(2);
      problems.add('[$where] $text ${at.join(' | ')}');
    };
    final rnd = Random(_seed);
    final sw = Stopwatch()..start();

    void log(String line) {
      // ignore: avoid_print
      print('STRESS ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s $line');
    }

    Future<void> p([int ms = 40]) => tester.pump(Duration(milliseconds: ms));

    var hits = 0;
    var misses = 0;
    Future<bool> tapIf(Finder f, {int wait = 40}) async {
      final hit = f.hitTestable();
      if (hit.evaluate().isEmpty) {
        // Auch ohne Treffer läuft die Zeit weiter: Sonst bliebe ein
        // Seitenübergang stehen und verdeckte alles (im Test, nicht in der App).
        misses++;
        await p(50);
        return false;
      }
      hits++;
      await tester.tap(hit.first, warnIfMissed: false);
      await p(wait);
      return true;
    }

    NavigatorState root() => tester.state<NavigatorState>(find.byType(Navigator).first);

    int tab() => tester.widget<NavigationBar>(find.byType(NavigationBar, skipOffstage: false)).selectedIndex;

    /// Wie die Zurück-Taste, aber nie über die Startseite hinaus (sonst
    /// schlösse Android die App).
    /// Schließt, was offen ist (Blatt, Dialog, Menü, Seite). Mit [system]
    /// wie die Zurück-Taste von Android, die auch den Tab wechselt.
    Future<void> back({bool settle = false, bool system = false}) async {
      if (root().canPop() || (system && tab() != 0)) {
        await tester.binding.handlePopRoute();
      }
      await p(60);
      // Auf Wunsch den Übergang ausklingen lassen, damit das Nächste antippbar ist.
      for (var i = 0; settle && i < 4; i++) {
        await p(80);
      }
    }

    Future<void> home() async {
      var popped = false;
      for (var i = 0; i < 8 && root().canPop(); i++) {
        await tester.binding.handlePopRoute();
        await p(80);
        popped = true;
      }
      // Den Übergang der letzten Seite ausklingen lassen.
      for (var i = 0; popped && i < 5; i++) {
        await p(80);
      }
    }

    /// Ein angezeigter Text (nicht ein Eingabefeld, das ihn gerade enthält).
    Finder textOf(String part) =>
        find.byWidgetPredicate((w) => w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').contains(part));

    const tabs = ['Scan', 'Bibliothek', 'Decks', 'Handel', 'Cardmarket'];
    Future<void> goTab(int i, {int wait = 40}) async {
      await home();
      final label = find.descendant(of: find.byType(NavigationBar, skipOffstage: false), matching: find.text(tabs[i]));
      if (!await tapIf(label, wait: wait) && label.evaluate().isNotEmpty) {
        // Was liegt über dem Knopf? Für die Fehlersuche im Test.
        final at = tester.getCenter(label.first);
        final path = tester.hitTestOnBinding(at).path.take(6).map((e) => e.target.runtimeType).join(' > ');
        log('Tab ${tabs[i]} nicht antippbar bei $at: $path');
        await p(150);
      }
    }

    Future<void> section(String name, Future<void> Function() body) async {
      if (_only.isNotEmpty && !_only.split(',').contains(name)) return;
      where = name;
      final before = problems.length;
      hits = 0;
      misses = 0;
      log('ABSCHNITT $name');
      try {
        await body();
      } catch (e, st) {
        final line = st.toString().split('\n').firstWhere((l) => l.contains('stresstest_test'), orElse: () => '');
        problems.add('[$name] Ablauf des Tests: ${e.toString().split('\n').first} $line');
      }
      await home();
      await p(200);
      log('ENDE $name, neue Meldungen: ${problems.length - before}, getippt $hits, nicht gefunden $misses');
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await p(1500);

    await section('Tabs im Takt', () async {
      for (var i = 0; i < 60; i++) {
        await goTab(rnd.nextInt(5), wait: 10 + rnd.nextInt(60));
      }
      // Scan und Bibliothek ganz schnell im Wechsel: Kamera auf, Kamera zu.
      for (var i = 0; i < 30; i++) {
        await goTab(i.isEven ? 0 : 1, wait: 15);
      }
      await goTab(0, wait: 1500);
    });

    await section('Scan', () async {
      await goTab(0, wait: 1500);
      for (var i = 0; i < 15; i++) {
        await tapIf(find.text(['Auto', 'Magic', 'Yu-Gi-Oh'][rnd.nextInt(3)]), wait: 20);
      }
      await tapIf(find.text('Auto'));
      for (var i = 0; i < 6; i++) {
        await tapIf(find.byTooltip('Sofort übernehmen'), wait: 30);
        await tapIf(find.byTooltip('Licht'), wait: 30);
      }
      // Das Feld für Zoom und Schärfe, wenn die Kamera läuft. Nach dem
      // schnellen Wechsel der Tabs muss sie wieder angehen.
      final kamera = find.byKey(const ValueKey('kamera'));
      final retry = find.text('Noch einmal versuchen');
      Future<void> waitForCamera() async {
        for (var i = 0; i < 60 && kamera.evaluate().isEmpty && retry.evaluate().isEmpty; i++) {
          await p(200);
        }
      }

      await waitForCamera();
      final noCamera = find.textContaining('keine Kamera').evaluate().isNotEmpty;
      if (noCamera) log('Gerät ohne Kamera (Simulator)');
      if (!noCamera && kamera.evaluate().isEmpty && retry.evaluate().isNotEmpty) {
        // Die App meldet, dass die Kamera nicht antwortet: Der neue Versuch
        // muss sie zurückbringen.
        log('Kamera antwortete nicht, Hinweis mit neuem Versuch erschien');
        await tapIf(retry, wait: 200);
        await waitForCamera();
      }
      if (!noCamera && kamera.evaluate().isEmpty) {
        final shown = find.byType(Text).hitTestable().evaluate().take(12).map((e) => (e.widget as Text).data).join(' | ');
        problems.add('[Scan] Kamera nach 12 s nicht bereit. Zu sehen: $shown');
      }
      if (kamera.evaluate().isNotEmpty) {
        for (var i = 0; i < 8; i++) {
          await tapIf(kamera, wait: 30);
        }
        if (find.text('Fertig').evaluate().isEmpty) await tapIf(kamera, wait: 300);
        final zoom = find.byKey(const ValueKey('zoomregler'));
        for (var i = 0; i < 6 && zoom.evaluate().isNotEmpty; i++) {
          await tester.drag(zoom, Offset(i.isEven ? 150 : -120, 0), warnIfMissed: false);
          await p(30);
        }
        for (var i = 0; i < 10; i++) {
          final switches = find.byType(Switch).hitTestable();
          if (switches.evaluate().isEmpty) break;
          await tester.tap(switches.at(rnd.nextInt(switches.evaluate().length)), warnIfMissed: false);
          await p(25);
        }
        final hell = find.byKey(const ValueKey('helligkeitsregler'));
        for (var i = 0; i < 4 && hell.evaluate().isNotEmpty; i++) {
          await tester.drag(hell, Offset(i.isEven ? 100 : -100, 0), warnIfMissed: false);
          await p(30);
        }
        await tapIf(find.text('Zurück auf 0'));
        await tapIf(find.text('Fertig'), wait: 200);
        // Ins Bild tippen: Fokus mit Rückmeldung.
        final view = tester.getRect(find.byType(CustomPaint).hitTestable().first);
        for (var i = 0; i < 20; i++) {
          await tester.tapAt(Offset(
            view.left + view.width * (0.1 + rnd.nextDouble() * 0.8),
            view.top + view.height * (0.15 + rnd.nextDouble() * 0.7),
          ));
          await p(15 + rnd.nextInt(80));
        }
        // Zwei Finger auseinander und zusammen.
        for (var i = 0; i < 4; i++) {
          final c = view.center;
          final a = await tester.startGesture(c - const Offset(40, 0), pointer: 10 + i * 2);
          final b = await tester.startGesture(c + const Offset(40, 0), pointer: 11 + i * 2);
          final d = i.isEven ? 60.0 : -30.0;
          for (var k = 0; k < 5; k++) {
            await a.moveBy(Offset(-d / 5, 0));
            await b.moveBy(Offset(d / 5, 0));
            await p(16);
          }
          await a.up();
          await b.up();
          await p(40);
        }
      } else {
        log('Keine Kamera, Feld für Zoom und Schärfe übersprungen');
      }
      // Suche von Hand: öffnen, tippen, schließen.
      for (var i = 0; i < 4; i++) {
        if (!await tapIf(find.byTooltip('Von Hand suchen'), wait: 120)) break;
        final field = find.byType(EditableText).hitTestable();
        if (field.evaluate().isNotEmpty) {
          await tester.enterText(field.first, ['Bolt', 'Dunkler Mag', '', 'ä€😀 ${'x' * 80}'][i]);
          await p(60);
        }
        await back();
      }
      // App in den Hintergrund und zurück, mehrmals schnell.
      // Die Reihenfolge der Zustände ist dieselbe wie beim Handy.
      void lifecycle(List<AppLifecycleState> states) {
        for (final st in states) {
          tester.binding.handleAppLifecycleStateChanged(st);
        }
      }

      for (var i = 0; i < 8; i++) {
        lifecycle(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
        // Im Hintergrund zeichnet Flutter keine Bilder: Hier wartet der Test
        // die Zeit ab, statt auf ein Bild zu warten, das nie kommt.
        await Future<void>.delayed(Duration(milliseconds: 20 + rnd.nextInt(120)));
        lifecycle(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
        await p(20 + rnd.nextInt(200));
      }
      // Nur kurz inaktiv, wie bei der Mitteilungszentrale.
      for (var i = 0; i < 6; i++) {
        lifecycle(const [AppLifecycleState.inactive]);
        await p(30);
        lifecycle(const [AppLifecycleState.resumed]);
        await p(30);
      }
      await p(1500);
    });

    await section('Bibliothek', () async {
      await goTab(1, wait: 300);
      final shown = find.byType(Text).hitTestable().evaluate().take(14).map((e) => (e.widget as Text).data).join(' | ');
      log('Bibliothek zeigt: $shown');
      const names = ['Lightning Bolt', 'Dark Magician', 'Counterspell', 'Kuriboh', 'Sol Ring', 'Raigeki'];
      final searchField = find.byType(TextField);
      Future<void> searchFor(String q) async {
        if (searchField.hitTestable().evaluate().isEmpty) return;
        await tester.enterText(searchField.hitTestable().first, q);
        await p(120);
      }

      // Über die Suche zur Karte, Blatt auf und wieder zu.
      for (var i = 0; i < 12; i++) {
        final name = names[rnd.nextInt(names.length)];
        await searchFor(name.split(' ').first);
        await tapIf(textOf(name), wait: 60 + rnd.nextInt(120));
        await back(settle: true);
      }
      // Eine Gruppe (zwei Versionen): Gruppe auf, eine Version auf.
      await searchFor('Lightning');
      if (await tapIf(textOf('Lightning Bolt'), wait: 300)) {
        await tapIf(find.textContaining('M10'), wait: 300);
        await home();
      }
      // Stückzahl im Blatt hoch und runter, so schnell es geht.
      await searchFor('Counterspell');
      if (await tapIf(textOf('Counterspell'), wait: 300)) {
        for (var i = 0; i < 15; i++) {
          await tapIf(find.byTooltip('Eine mehr'), wait: 10);
        }
        for (var i = 0; i < 25; i++) {
          await tapIf(find.byTooltip('Eine weniger'), wait: 10);
        }
        await back(settle: true);
      }
      for (var i = 0; i < 8; i++) {
        await tapIf(find.byTooltip('Als Album zeigen'), wait: 30);
        await tapIf(find.byTooltip('Als Liste zeigen'), wait: 30);
      }
      for (var i = 0; i < 6; i++) {
        if (await tapIf(find.byWidgetPredicate((w) => w is PopupMenuButton && '${w.tooltip}'.startsWith('Sortieren')),
            wait: 150)) {
          final items = find.byType(CheckedPopupMenuItem<String>).hitTestable();
          if (items.evaluate().isNotEmpty) {
            await tester.tap(items.at(rnd.nextInt(items.evaluate().length)), warnIfMissed: false);
          } else {
            await back();
          }
          await p(80);
        }
      }
      for (final q in ['b', 'bl', 'blitz', '', 'Dunkler', 'zzzz', '']) {
        await searchFor(q);
      }
      // Menü auf, zu, und die Kartenliste mit Unsinn.
      for (var i = 0; i < 4; i++) {
        await tapIf(find.byIcon(Icons.adaptive.more), wait: 120);
        await back();
      }
      await tapIf(find.byIcon(Icons.adaptive.more), wait: 150);
      if (await tapIf(find.text('Importieren'), wait: 200) && await tapIf(find.text('Kartenliste einfügen'), wait: 200)) {
        final f = find.byType(TextField).hitTestable();
        if (f.evaluate().isNotEmpty) await tester.enterText(f.last, '3 Lightning Bolt\nunsinn ### \n0 Kuriboh\n\n');
        await p(100);
        await back();
      }
    });

    await section('Decks', () async {
      await goTab(2, wait: 300);
      for (var i = 0; i < 20; i++) {
        await tapIf(find.widgetWithText(ChoiceChip, ['Alle', 'Magic', 'Yu-Gi-Oh'][rnd.nextInt(3)]), wait: 15);
      }
      await tapIf(find.widgetWithText(ChoiceChip, 'Magic'), wait: 100);
      for (var i = 0; i < 30; i++) {
        await tapIf(find.byTooltip(['Weiß', 'Blau', 'Schwarz', 'Rot', 'Grün'][rnd.nextInt(5)]), wait: 15);
      }
      await tapIf(find.widgetWithText(ChoiceChip, 'Alle'), wait: 100);
      for (var i = 0; i < 10; i++) {
        await tapIf(find.text(['Burn', 'Elfen', 'Drachen', 'Kontrolle', 'Hand-Traps'][rnd.nextInt(5)]),
            wait: 40 + rnd.nextInt(150));
        await back();
      }
      if (await tapIf(find.text('Burn'), wait: 400)) {
        for (var i = 0; i < 4; i++) {
          if (await tapIf(find.text('Lightning Bolt'), wait: 200)) {
            for (var k = 0; k < 12; k++) {
              await tapIf(find.byTooltip(k < 6 ? 'Eine mehr' : 'Eine weniger'), wait: 10);
            }
            await back();
          }
        }
        await tapIf(find.byIcon(Icons.adaptive.more), wait: 150);
        await tapIf(find.text('Fehlende zum Kauf vormerken'), wait: 300);
        await home();
      }
      // Neues Deck anlegen, umbenennen, löschen.
      for (var i = 0; i < 3; i++) {
        if (!await tapIf(find.byTooltip('Neues Deck'), wait: 200)) break;
        final f = find.byType(TextField).hitTestable();
        if (f.evaluate().isNotEmpty) await tester.enterText(f.first, 'Test $i');
        await p(50);
        await back();
      }
    });

    await section('Handel', () async {
      await goTab(3, wait: 300);
      for (var i = 0; i < 20; i++) {
        await tapIf(find.text(i.isEven ? 'Einkauf' : 'Verkauf'), wait: 15);
      }
      for (var i = 0; i < 8; i++) {
        if (await tapIf(find.byTooltip('Status'), wait: 120)) {
          final items = find.byType(CheckedPopupMenuItem<String?>).hitTestable();
          if (items.evaluate().isNotEmpty) {
            await tester.tap(items.at(rnd.nextInt(items.evaluate().length)), warnIfMissed: false);
          } else {
            await back();
          }
          await p(60);
        }
      }
      // Status über das Symbol in der Zeile ändern.
      for (var i = 0; i < 10; i++) {
        if (await tapIf(find.byTooltip('Status ändern'), wait: 150)) {
          final items = find.byType(PopupMenuItem<String>).hitTestable();
          if (items.evaluate().isNotEmpty) {
            await tester.tap(items.at(rnd.nextInt(items.evaluate().length)), warnIfMissed: false);
            await p(150);
            // Die Frage, ob ein Einkauf in die Bibliothek soll.
            await tapIf(find.text('Nein, ich scanne'), wait: 60);
          } else {
            await back();
          }
        }
      }
      await tapIf(find.text('Einkauf'), wait: 60);
      if (await tapIf(find.byTooltip('Status'), wait: 120)) {
        await tapIf(find.textContaining('Alle ('), wait: 100);
      }
      for (var i = 0; i < 3; i++) {
        final rows = find.byType(ListTile).hitTestable();
        if (rows.evaluate().isEmpty) break;
        await tester.tap(rows.at(rnd.nextInt(rows.evaluate().length)), warnIfMissed: false);
        await p(250);
        final fields = find.byType(TextField).hitTestable();
        for (var k = 0; k < fields.evaluate().length; k++) {
          await tester.enterText(fields.at(k), ['12,5', 'Max', 'Bestellung 4711', 'abc', '-3'][(i + k) % 5]);
          await p(20);
        }
        for (var k = 0; k < 8; k++) {
          await tapIf(find.byTooltip(k.isEven ? 'Eine mehr' : 'Eine weniger'), wait: 10);
        }
        await back();
      }
    });

    await section('Einstellungen', () async {
      for (var round = 0; round < 2; round++) {
        await goTab(1, wait: 100);
        if (!await tapIf(find.byTooltip('Einstellungen'), wait: 300)) break;
        for (final page in ['Darstellung', 'Scan', 'Kartendaten', 'Kartenbilder', 'Cardmarket-Preise', 'Sicherung',
            'Über Deckfux']) {
          if (await tapIf(find.text(page), wait: 80 + rnd.nextInt(150))) await back();
        }
        if (await tapIf(find.text('Darstellung'), wait: 200)) {
          for (var i = 0; i < 9; i++) {
            await tapIf(find.text(['Hell', 'Dunkel', 'Wie das Gerät'][i % 3]), wait: 30);
          }
          await back();
        }
        if (await tapIf(find.text('Scan'), wait: 200)) {
          for (var i = 0; i < 8; i++) {
            final switches = find.byType(Switch).hitTestable();
            if (switches.evaluate().isEmpty) break;
            await tester.tap(switches.at(i % switches.evaluate().length), warnIfMissed: false);
            await p(40);
          }
          await back();
        }
        await home();
      }
    });

    await section('Cardmarket', () async {
      for (var i = 0; i < 10; i++) {
        await goTab(4, wait: 50 + rnd.nextInt(200));
        await goTab(rnd.nextInt(4), wait: 30);
      }
      await goTab(4, wait: 2500);
      for (var i = 0; i < 4; i++) {
        await back(system: true);
      }
    });

    await section('Zufallslauf', () async {
      // Tippt wahllos auf alles Antippbare in Bibliothek, Decks und Handel.
      // Ausgenommen ist, was lädt, teilt, löscht im Großen oder die App
      // verlässt: Das prüft dieser Lauf nicht.
      const blocked = [
        'einstellungen', 'kartendaten', 'laden', 'aktualisieren', 'sicherung', 'export', 'import', 'teilen',
        'browser', 'leeren', 'preise neu', 'protokoll', 'datenschutz', 'github', 'lizenz', 'datei',
        // Ko-fi öffnet den Browser, die App läuft dann im Hintergrund weiter.
        'ko-fi', 'unterstützen', 'kaffee', 'zwischenablage',
      ];
      String describe(Element e) {
        final parts = <String>[];
        void visit(Element x) {
          final w = x.widget;
          if (w is Text) parts.add(w.data ?? w.textSpan?.toPlainText() ?? '');
          if (w is RichText) parts.add(w.text.toPlainText());
          if (w is Tooltip) parts.add(w.message ?? '');
          x.visitChildren(visit);
        }

        visit(e);
        var up = 0;
        e.visitAncestorElements((a) {
          final w = a.widget;
          if (w is Tooltip) parts.add(w.message ?? '');
          if (w is IconButton) parts.add(w.tooltip ?? '');
          if (w is PopupMenuButton) parts.add(w.tooltip ?? '');
          return ++up < 6;
        });
        return parts.join(' ').toLowerCase();
      }

      const texts = ['Bolt', '3 Lightning Bolt\n2 Counterspell', '12,50', '', 'ä€😀', 'Deck Nummer 1', '9999'];
      await goTab(1, wait: 200);
      final count = <String, int>{};
      void note(String k) => count[k] = (count[k] ?? 0) + 1;
      for (var step = 0; step < _steps; step++) {
        if (step % 50 == 0) {
          log('Zufallslauf Schritt $step, Tab ${tab()}, Seiten ${root().canPop() ? 'offen' : 'keine'}, '
              'Meldungen bisher ${problems.length}, $count');
        }
        if (!root().canPop() && (tab() == 0 || tab() == 4)) {
          await goTab(1 + rnd.nextInt(3), wait: 80);
          note('tab');
          continue;
        }
        if (rnd.nextDouble() < 0.04) {
          await back(system: true);
          note('zurück');
          continue;
        }
        if (!root().canPop() && rnd.nextDouble() < 0.05) {
          await goTab(1 + rnd.nextInt(3), wait: 40);
          note('tab');
          continue;
        }
        final fields = find.byType(EditableText).hitTestable();
        if (fields.evaluate().isNotEmpty && rnd.nextDouble() < 0.15) {
          await tester.enterText(fields.at(rnd.nextInt(fields.evaluate().length)), texts[rnd.nextInt(texts.length)]);
          await p(30);
          note('text');
          continue;
        }
        final candidates = find
            .byWidgetPredicate((w) => w is InkWell && w.onTap != null)
            .hitTestable()
            .evaluate()
            .where((e) {
              if (find.descendant(of: find.byType(NavigationBar), matching: find.byWidget(e.widget)).evaluate().isNotEmpty) {
                return false;
              }
              final d = describe(e);
              return !blocked.any(d.contains);
            })
            .toList();
        if (candidates.isEmpty) {
          await back();
          note('leer');
          continue;
        }
        final target = candidates[rnd.nextInt(candidates.length)];
        final box = target.renderObject;
        if (box is! RenderBox || !box.hasSize) {
          note('ohne Fläche');
          await p(20);
          continue;
        }
        await tester.tapAt(box.localToGlobal(box.size.center(Offset.zero)));
        note('tippen');
        await p(rnd.nextDouble() < 0.2 ? 250 : 25 + rnd.nextInt(60));
      }
      log('Zufallslauf: $count');
    });

    FlutterError.onError = original;
    log('FERTIG nach ${sw.elapsed.inSeconds} s, ${problems.length} Meldungen');
    final unique = <String, int>{};
    for (final pr in problems) {
      unique[pr] = (unique[pr] ?? 0) + 1;
    }
    for (final e in unique.entries) {
      log('MELDUNG ${e.value}× ${e.key}');
    }
    // Zwischenablage leeren, die der Test befüllt haben kann.
    await Clipboard.setData(const ClipboardData(text: ''));
    db.db.close();
    expect(unique.keys.toList(), isEmpty);
  });
}
