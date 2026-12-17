// Seite „Mehrere Karten“ (Polish-Durchlauf Dezember): was die Liste nach
// dem Foto sagt, das Blatt einer abgehakten Karte, Seltenheit und Deck,
// Speichern, Verlassen und selbst Auslösen. Das Foto ist eine Fläche mit
// sanftem Verlauf; welche Karten darauf liegen, sagt die nachgebaute
// Texterkennung, was sie sind, das nachgebaute Nachschlagen.
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart' show CameraPreview;
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/data/ygo_rarity.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/scan_prefs.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import '../integration_test/support/fake_camera.dart';

/// Eine Textzeile einer Karte, die in [card] liegt, in Anteilen der Karte
/// (wie im Test des Kartenfinders).
RawLine at(Rect card, String text, double left, double cy, double w, [double h = 0.03]) => RawLine(
      text,
      Rect.fromLTWH(card.left + left * card.width, card.top + (cy - h / 2) * card.height, w * card.width, h * card.height),
    );

/// Die Zeilen einer Magic-Karte.
List<RawLine> magic(Rect c, String title) => [
      at(c, title, 0.085, 0.07, 0.5, 0.035),
      at(c, 'Kreatur — Elf, Krieger', 0.085, 0.585, 0.55),
      at(c, 'Wenn die Kreatur ins Spiel kommt, ziehe eine Karte.', 0.09, 0.66, 0.8),
      at(c, 'Sie hat Eile, solange du am Zug bist.', 0.09, 0.70, 0.7),
      at(c, 'Illus. Jemand', 0.07, 0.93, 0.3, 0.02),
      at(c, '™ & © 1993–2010 Wizards of the Coast LLC 23/244', 0.07, 0.95, 0.7, 0.02),
    ];

/// Die Zeilen einer Yu-Gi-Oh-Monsterkarte.
List<RawLine> monster(Rect c, String title) => [
      at(c, title, 0.085, 0.07, 0.6, 0.035),
      at(c, 'MAMS-DE077', 0.68, 0.725, 0.22, 0.02),
      at(c, '[UNTERWELTLER/EFFEKT]', 0.085, 0.77, 0.4, 0.02),
      at(c, 'Du kannst diese Karte abwerfen und 1 Monster wählen.', 0.085, 0.80, 0.8, 0.02),
      at(c, 'Der Effekt gilt nur einmal pro Spielzug.', 0.085, 0.83, 0.7, 0.02),
      at(c, 'ATK/1800 DEF/ 600', 0.55, 0.917, 0.36, 0.02),
      at(c, '25784595', 0.05, 0.955, 0.14, 0.018),
      at(c, '©2020 Studio Dice/SHUEISHA, TV TOKYO, KONAMI', 0.45, 0.955, 0.45, 0.018),
    ];

/// Wo die Karte auf dem Foto liegt.
const Rect spot = Rect.fromLTWH(100, 100, 600, 838);

/// Liest auf jedem Ausschnitt die Zeilen, die darin liegen.
class _FakeOcr extends TextRecognitionService {
  _FakeOcr(this.lines);

  final List<RawLine> lines;

  @override
  Future<List<RawLine>> readGray(GrayImage gray, Rect region, {int slot = 1}) async =>
      [for (final l in lines) if (region.contains(l.box.center)) l];
}

/// Schlägt jede gelesene Karte nach [answer] nach.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  ScanResult Function(ScanSnapshot s) answer =
      (s) => ScanResult(game: Game.magic, confidence: Confidence.nichtGefunden, candidates: const [], summary: '');

  @override
  Future<ScanResult> resolve(ScanSnapshot s) async => answer(s);
}

CardCandidate card(Game game, String name, int id, {String set = 'TST'}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset $set',
      setCode: set,
      collectorNumber: '$id',
      cardmarketId: id,
      price: const PriceInfo(trend: 1, low: 0.5, avg7: 2, avg30: 3),
    );

ScanResult sure(CardCandidate c) => ScanResult(game: c.game, confidence: Confidence.sicher, candidates: [c], summary: '');

ScanResult versions(List<CardCandidate> all) =>
    ScanResult(game: all.first.game, confidence: Confidence.auswahl, candidates: all, summary: '');

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  /// Ein Foto mit sanftem Verlauf: Es hat genug Zeichnung, damit die Seite
  /// selbst auslösen kann, aber keine Kanten, die wie Karten aussehen.
  late String photo;

  setUpAll(() {
    final dir = Directory.systemTemp.createTempSync('mehrfachseite');
    photo = '${dir.path}/foto.png';
    final image = img.Image(width: 900, height: 1040);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        final v = 30 + (100 * x ~/ image.width) + (100 * y ~/ image.height);
        image.setPixelRgb(x, y, v, v, v);
      }
    }
    File(photo).writeAsBytesSync(img.encodePng(image));
  });

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('mehrfach').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  /// Lässt Bild, Isolate und Dateien arbeiten, bis [done] gilt.
  Future<void> until(WidgetTester tester, bool Function() done, {int rounds = 200, int realMs = 15}) async {
    for (var i = 0; i < rounds && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: realMs)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Einige Schritte, etwa bis ein Blatt offen oder zu ist.
  Future<void> steps(WidgetTester tester, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final head = find.byKey(const ValueKey('stand'));
  String text(WidgetTester tester, Finder f) => tester.widget<Text>(f).data ?? '';

  /// Die Liste steht: Das Foto ist gelesen, jede Karte nachgeschlagen.
  bool listed(WidgetTester tester) =>
      head.evaluate().isNotEmpty &&
      !text(tester, head).endsWith('…') &&
      find.text('wird gesucht …').evaluate().isEmpty;

  /// Die Seite über einem leeren Scan, wie der Scan sie öffnet.
  Widget host(Widget Function() page) => MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('oeffnen'),
                onPressed: () => Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => page())),
                child: const Text('Scan'),
              ),
            ),
          ),
        ),
      );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Seltenheiten der Karte in ihrem Set, wie gemerkt.
  void rarities(String name, String setName, List<String> all) => db.db.execute(
        'INSERT INTO card_texts (k, json) VALUES (?, ?)',
        ['rar|${normYgoName(name)}|$setName', '[${all.map((r) => '"$r"').join(',')}]'],
      );

  group('Liste nach dem Foto', () {
    /// Öffnet die Seite mit dem Foto und wartet, bis die Liste steht.
    Future<void> open(
      WidgetTester tester, {
      required List<RawLine> lines,
      required ScanResult Function(ScanSnapshot s) answer,
      ScanTarget goal = const ScanTarget.library(),
      bool auto = true,
    }) async {
      phone(tester);
      lookup.answer = answer;
      await tester.pumpWidget(host(() => MultiScanScreen(
            lookup: lookup,
            session: lib,
            ocr: _FakeOcr(lines),
            goal: goal,
            trade: trade,
            auto: auto,
            photo: photo,
          )));
      await tester.tap(find.byKey(const ValueKey('oeffnen')));
      await until(tester, () => listed(tester));
    }

    testWidgets('Sicher erkannt, aber nicht abgehakt: Die Zeile sagt es, statt „Nicht sicher“', (tester) async {
      final elf = card(Game.magic, 'Elvish Mystic', 11);
      await open(tester, lines: magic(spot, 'Elvish Mystic'), answer: (_) => sure(elf), auto: false);
      expect(text(tester, head), '0 abgehakt, 1 offen');
      expect(find.text('Sicher erkannt: antippen und übernehmen'), findsOneWidget);
      expect(find.textContaining('Nicht sicher'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('„Nur scannen“: Die sicher erkannte Karte ohne Haken wird gezeigt, nicht übernommen', (tester) async {
      setScanOnly(db, null, true);
      final elf = card(Game.magic, 'Elvish Mystic', 11);
      await open(tester, lines: magic(spot, 'Elvish Mystic'), answer: (_) => sure(elf), auto: false);
      expect(find.text('Sicher erkannt: antippen und zeigen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Side Deck als Ziel: Die Zeile unter dem Stand nennt es', (tester) async {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final elf = card(Game.magic, 'Elvish Mystic', 11);
      await open(tester,
          lines: magic(spot, 'Elvish Mystic'), answer: (_) => sure(elf), goal: ScanTarget.deck(deck.id, side: true));
      expect(text(tester, find.byKey(const ValueKey('ziel-zeile'))), 'in: Elfen · Sideboard');
      expect(tester.takeException(), isNull);
    });

    testWidgets('„Nur scannen“: Die Zeile unter dem Stand sagt „wird hinzugefügt“ wie die Karte', (tester) async {
      setScanOnly(db, null, true);
      final box = lib.addFolder('Binder')!;
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash), goal: ScanTarget.folder(box.id));
      final line = find.byKey(const ValueKey('ziel-zeile'));
      expect(text(tester, line), 'Nur scannen · nichts wird hinzugefügt');
      await tester.tap(find.byIcon(scanOnlyIcon));
      await steps(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('gescannt-hinzufuegen')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('gescannt-hinzufuegen')));
      await steps(tester);
      expect(text(tester, line), 'Nur scannen · 1 Karte wird hinzugefügt · in „Binder“');
      expect(find.textContaining('vorgemerkt'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Das Blatt einer abgehakten Karte ist gebaut wie die übrigen und sagt „Version ändern“', (tester) async {
      final a = card(Game.yugioh, 'Ash Blossom', 5, set: 'AAA'), b = card(Game.yugioh, 'Ash Blossom', 6, set: 'BBB');
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => versions([a, b]));
      // Die Version wählen: Danach ist die Karte abgehakt.
      await tester.tap(find.text('2 Versionen: antippen und wählen'));
      await steps(tester);
      await tester.tap(find.byType(CandidateTile).first);
      await tester.pump();
      await tester.tap(find.text('Übernehmen'));
      await steps(tester);
      expect(text(tester, head), '1 Karte erkannt');

      await tester.tap(find.byIcon(Icons.check_circle));
      await steps(tester);
      final sheet = find.byType(SheetBody);
      expect(sheet, findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('Ash Blossom')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.byTooltip('Schließen')), findsOneWidget);
      expect(tester.widget<GroupRow>(find.widgetWithText(GroupRow, 'Seltenheit')).value, 'Keine Angabe');
      expect(find.widgetWithText(GroupRow, 'Version ändern'), findsOneWidget);
      expect(find.text('Andere Version wählen'), findsNothing);
      expect(find.descendant(of: sheet, matching: find.byType(GroupRow)), findsNWidgets(3));
      expect(find.descendant(of: sheet, matching: find.byType(ListTile)), findsNothing);

      await tester.tap(find.text('Nicht übernehmen'));
      await steps(tester);
      expect(sheet, findsNothing);
      expect(text(tester, head), '0 abgehakt, 1 offen');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Eine gewählte Seltenheit lässt sich zurücknehmen', (tester) async {
      db.setMeta('ygo_ask_version', '1');
      rarities('Ash Blossom', 'Testset TST', ['Rare', 'Ultra Rare']);
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash));
      await tester.tap(find.widgetWithText(TextButton, 'Seltenheit'));
      await steps(tester);
      // Noch keine gewählt: Die leere Wahl überspringt nur die Frage.
      expect(find.text('Überspringen'), findsOneWidget);
      await tester.tap(find.text('Ultra Rare'));
      await steps(tester);
      expect(find.textContaining('Ultra Rare'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.check_circle));
      await steps(tester);
      expect(tester.widget<GroupRow>(find.widgetWithText(GroupRow, 'Seltenheit')).value, 'Ultra Rare');
      await tester.tap(find.widgetWithText(GroupRow, 'Seltenheit'));
      await steps(tester);
      // Die gewählte steht angehakt da, „Keine Angabe“ nimmt sie zurück.
      expect(tester.widget<GroupCheck>(find.widgetWithText(GroupCheck, 'Ultra Rare')).selected, isTrue);
      expect(find.text('Überspringen'), findsNothing);
      await tester.tap(find.text('Keine Angabe'));
      await steps(tester);
      expect(find.textContaining('Ultra Rare'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('fertig')));
      await steps(tester);
      expect(find.byType(MultiScanScreen), findsNothing);
      expect(lib.entries.single.rarity, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Seltenheit gewählt, Deck als Ziel: Die Deckzeile bekommt die Version dieser Seltenheit',
        (tester) async {
      db.setMeta('ygo_ask_version', '1');
      rarities('Ash Blossom', 'Testset TST', ['Rare', 'Ultra Rare']);
      // Zwei Versionen bei Cardmarket, jede mit ihrer Seltenheit.
      db.db.execute("INSERT INTO products VALUES (101,3,'Ash Blossom','ash blossom',55,6680,'2020-01-01')");
      db.db.execute("INSERT INTO products VALUES (102,3,'Ash Blossom','ash blossom',55,6680,'2020-01-01')");
      YgoRarity(db)
        ..learn(101, 1, 'Rare')
        ..learn(102, 2, 'Ultra Rare');
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      final ash = card(Game.yugioh, 'Ash Blossom', 101);
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash), goal: ScanTarget.deck(deck.id));
      await tester.tap(find.widgetWithText(TextButton, 'Seltenheit'));
      await steps(tester);
      await tester.tap(find.text('Ultra Rare'));
      await steps(tester);
      await tester.tap(find.byKey(const ValueKey('fertig')));
      await steps(tester);
      final entry = lib.entries.single;
      expect((entry.rarity, entry.card.cardmarketId), ('Ultra Rare', 102));
      // Deck und Bibliothek meinen dieselbe Version.
      expect(trade.lines(deck).single.card?.cardmarketId, 102);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Deutsche Drucke stehen in der Auswahl vorn, die übrigen eingeklappt, wie im Einzelscan',
        (tester) async {
      db.db.execute('INSERT INTO mtg_prints_de (set_code, collector_number, id) VALUES (?,?,?)', ['roe', '213', 'abroe']);
      CardCandidate druck(String set, String number, int id) => CardCandidate(
            game: Game.magic,
            name: 'Wildheart Invoker',
            language: 'DE',
            setName: 'Set $set',
            setCode: set.toUpperCase(),
            collectorNumber: number,
            cardmarketId: id,
          );
      await open(tester,
          lines: magic(spot, 'Wildherz-Beschwörer'),
          answer: (_) => versions([druck('a25', '194', 301), druck('roe', '213', 302), druck('ddp', '26', 303)]));
      await tester.tap(find.text('3 Versionen: antippen und wählen'));
      await steps(tester);
      expect(find.byType(ResultSheet), findsOneWidget);
      expect([for (final t in tester.widgetList<CandidateTile>(find.byType(CandidateTile))) t.card.setCode], ['ROE']);
      expect(find.text('2 weitere Drucke, auf Deutsch nicht bekannt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zweimal Zurück schließt nur die Seite, der Scan darunter bleibt', (tester) async {
      await open(tester, lines: const [], answer: (_) => throw StateError('nichts zu suchen'));
      expect(text(tester, head), 'Keine Karte erkannt');
      // Zweimal schnell hintereinander, bevor die Seite zu ist.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(navigator.maybePop());
      unawaited(navigator.maybePop());
      await steps(tester);
      expect(find.byType(MultiScanScreen), findsNothing);
      expect(find.text('Scan'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch heißt der Knopf im Scan wie die Seite: „Several“', (tester) async {
      appLanguage = AppLanguage.en;
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MultiScanPill(onTap: () {}))));
      expect(find.text('Several'), findsOneWidget);
      expect(find.text('Multiple'), findsNothing);
    });
  });

  group('Kamera', () {
    late FakeCamera camera;
    late List<Object?> haptics;

    // Die Fragen ans Gerät (Bildwinkel, Nahfokus) bleiben im Test sonst
    // ohne Antwort hängen.
    const device = MethodChannel('tcg_collector/wach');

    setUp(() {
      haptics = [];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async => null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
        return null;
      });
    });

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final preview = find.byType(CameraPreview);
    final hint = find.byKey(const ValueKey('bisher'));

    /// Die Kamera ist da, und das Foto davor ist ganz verarbeitet (es wird
    /// nach dem Lesen noch beiseitegelegt; bis dahin steht „Ruhig halten“).
    Future<void> back(WidgetTester tester) => until(
        tester, () => preview.evaluate().isNotEmpty && !text(tester, hint).startsWith('Ruhig halten'));

    /// Öffnet die Seite mit der nachgebauten Kamera. Mit [frames] liefert
    /// sie ein ruhiges Bild, und die Seite löst nach [hold] selbst aus.
    Future<void> open(
      WidgetTester tester, {
      required List<RawLine> lines,
      required ScanResult Function(ScanSnapshot s) answer,
      ScanTarget goal = const ScanTarget.library(),
      bool frames = false,
      Duration hold = const Duration(minutes: 30),
    }) async {
      phone(tester);
      camera = FakeCamera(photo)..frames = frames;
      CameraPlatform.instance = camera;
      ScanPrefs(db)
        ..autoShoot = frames
        ..focusSeries = false
        ..autoExposure = false;
      lookup.answer = answer;
      await tester.pumpWidget(host(() => MultiScanScreen(
            lookup: lookup,
            session: lib,
            ocr: _FakeOcr(lines),
            goal: goal,
            trade: trade,
            steadyHold: hold,
          )));
      await tester.tap(find.byKey(const ValueKey('oeffnen')));
      await back(tester);
    }

    Future<void> shoot(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('ausloesen')));
      await until(tester, () => listed(tester));
    }

    /// Schließt die Seite, damit nichts mehr läuft, wenn der Test endet.
    Future<void> leave(WidgetTester tester) async {
      await tester.pageBack();
      await until(tester, () => find.byType(MultiScanScreen).evaluate().isEmpty);
    }

    final ash = card(Game.yugioh, 'Ash Blossom', 5);

    testWidgets('Keine Karte erkannt: Der Hauptknopf nimmt ein neues Foto auf, „Nochmal“ fällt weg', (tester) async {
      await open(tester, lines: const [], answer: (_) => throw StateError('nichts zu suchen'));
      await shoot(tester);
      expect(text(tester, head), 'Keine Karte erkannt');
      final next = find.byKey(const ValueKey('weiter'));
      expect(find.descendant(of: next, matching: find.text('Neues Foto')), findsOneWidget);
      expect(find.text('Speichern & weiter'), findsNothing);
      expect(find.byKey(const ValueKey('nochmal')), findsNothing);

      await tester.tap(next);
      await back(tester);
      // Nichts gespeichert, kein Foto gezählt: Die Kamera sagt wieder, wie es geht.
      expect(text(tester, hint), isNot(contains('übernommen')));
      await shoot(tester);
      expect(camera.pictures, 2);
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('„Speichern & weiter“ nennt, wie viele Karten eine Lücke im Deck gefüllt haben', (tester) async {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const [(1, 'Ash Blossom')]);
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash), goal: ScanTarget.deck(deck.id));
      await shoot(tester);
      await tester.tap(find.byKey(const ValueKey('weiter')));
      await back(tester);
      expect(text(tester, hint), '1 Karte aus 1 Foto übernommen · 1 fehlte im Deck. Weiter mit der nächsten Seite.');
      expect(trade.lines(deck).single.quantity, 1, reason: 'gefüllt, nicht gewachsen');
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('„Speichern & weiter“ ist zu spüren', (tester) async {
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash));
      await shoot(tester);
      haptics.clear();
      await tester.tap(find.byKey(const ValueKey('weiter')));
      await back(tester);
      expect(lib.count, 1);
      expect(haptics, ['HapticFeedbackType.mediumImpact']);
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zweimal „Speichern & weiter“ zählt das Foto einmal', (tester) async {
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash));
      await shoot(tester);
      // Zwei Tipper, bevor die Kamera wieder da ist.
      final next = tester.widget<FilledButton>(find.byKey(const ValueKey('weiter')));
      next.onPressed!();
      next.onPressed!();
      await back(tester);
      expect(text(tester, hint), '1 Karte aus 1 Foto übernommen. Weiter mit der nächsten Seite.');
      expect(lib.count, 1);
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Dieselbe Seite nach „Speichern & weiter“: Der Hinweis bestätigt erst das Speichern', (tester) async {
      await open(tester, lines: monster(spot, 'Ash Blossom'), answer: (_) => sure(ash), frames: true);
      // Erst wenn die Seite das Bild kennt, gilt das Foto als „eben“.
      final ring = find.descendant(
          of: find.byKey(const ValueKey('ausloesen')), matching: find.byType(CircularProgressIndicator));
      await until(tester, () => ring.evaluate().isNotEmpty, realMs: 60);
      expect(ring, findsOneWidget);
      await shoot(tester);
      await tester.tap(find.byKey(const ValueKey('weiter')));
      await back(tester);
      await until(tester, () => text(tester, hint).contains('Umblättern'), realMs: 60);
      expect(text(tester, hint), '1 Karte aus 1 Foto übernommen. Umblättern, dann löst die App wieder aus.');
      expect(camera.pictures, 1, reason: 'dieselbe Seite nicht noch einmal');
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Selbst auslösen wartet, solange „Scannen in“ offen ist', (tester) async {
      await open(tester,
          lines: monster(spot, 'Ash Blossom'),
          answer: (_) => sure(ash),
          frames: true,
          hold: const Duration(milliseconds: 1500));
      await tester.tap(find.byKey(const ValueKey('ziel')));
      await steps(tester, 4);
      expect(find.text('Scannen in'), findsOneWidget);
      // Das Bild ist länger ruhig, als die Seite sonst wartet.
      await until(tester, () => false, rounds: 50, realMs: 60);
      expect(camera.pictures, 0, reason: 'kein Foto unter dem Blatt');

      await tester.tap(find.byTooltip('Schließen').last);
      await until(tester, () => camera.pictures > 0, rounds: 120, realMs: 60);
      expect(camera.pictures, 1, reason: 'danach löst sie wieder selbst aus');
      await until(tester, () => listed(tester));
      await leave(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zurück im Scan sagt ein kurzer Hinweis, wie viele Karten das Foto gebracht hat', (tester) async {
      phone(tester);
      camera = FakeCamera(photo);
      CameraPlatform.instance = camera;
      ScanPrefs(db)
        ..autoShoot = false
        ..focusSeries = false
        ..autoExposure = false;
      lookup.answer = (_) => sure(ash);
      final settings = AppSettings(db)
        ..games = [Game.yugioh]
        ..multiScan = true;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ScanScreen(
          active: true,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: _FakeOcr(monster(spot, 'Ash Blossom')),
          onShowList: () {},
          settings: settings,
          trade: trade,
        ),
      ));
      final pill = find.byKey(const ValueKey('mehrere'));
      await until(tester, () => pill.evaluate().isNotEmpty);
      await tester.tap(pill);
      await until(tester, () => find.byKey(const ValueKey('ausloesen')).evaluate().isNotEmpty);
      await shoot(tester);
      await tester.tap(find.byKey(const ValueKey('fertig')));
      const note = '1 Karte mit dem Foto übernommen';
      await until(tester, () => find.text(note).evaluate().isNotEmpty);
      expect(find.text(note), findsOneWidget);
      expect(lib.count, 1);
      // Nach ein paar Sekunden geht der Hinweis wieder.
      await tester.pump(const Duration(seconds: 5));
      expect(find.text(note), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
