// Der Zähler für Lebenspunkte als Seite: Magic-Felder, Yu-Gi-Oh-Rechner,
// Blätter, Wechsel des Spiels und der Weg dorthin aus den Decks.
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/play/life_colors.dart';
import 'package:tcg_collector/play/life_counter_screen.dart';
import 'package:tcg_collector/play/life_game.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;
  late DateTime now;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('zaehler').path}/t.sqlite');
    now = DateTime(2026, 12, 18, 20);
  });

  tearDown(() {
    activeGames = Game.values;
    appLanguage = AppLanguage.de;
  });

  Future<void> open(
    WidgetTester tester,
    LifeCounter counter, {
    Size size = const Size(390, 844),
    Random? random,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: LifeCounterScreen(counter: counter, random: random, clock: () => now),
    ));
    await tester.pumpAndSettle();
  }

  String life(WidgetTester tester, int player) => tester.widget<Text>(find.byKey(ValueKey('leben-$player'))).data!;

  Finder inPanel(int player, IconData icon) =>
      find.descendant(of: find.byKey(ValueKey('leben-feld-$player')), matching: find.byIcon(icon));

  /// Plus oder Minus einer Zeile mit Stückzahl in einem Blatt.
  Future<void> step(WidgetTester tester, String key, {bool up = true, int times = 1}) async {
    final button = find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byTooltip(up ? 'Eine mehr' : 'Eine weniger'),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    for (var i = 0; i < times; i++) {
      await tester.tap(button);
      await tester.pump();
    }
  }

  Future<void> menu(WidgetTester tester, String entry) async {
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();
  }

  /// Wählt in einem der Chips über den Feldern (Format, Spieler) einen Eintrag.
  Future<void> chip(WidgetTester tester, String key, String entry) async {
    // Mit der breiten Testschrift reicht die Zeile über den Rand hinaus.
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<Object>, entry));
    await tester.pumpAndSettle();
  }

  testWidgets('Magic: Tippen ändert um 1, Halten um 10, Rückgängig nimmt es zurück', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    expect(find.byKey(const ValueKey('leben-feld-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('leben-feld-2')), findsNothing);
    expect(life(tester, 0), '20');
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('leben-zurueck'))).onPressed, isNull);
    // Solange der Zähler offen ist, bleibt der Bildschirm an.
    expect(KeepAwake.active, isTrue);

    for (var i = 0; i < 3; i++) {
      await tester.tap(inPanel(0, Icons.remove));
      await tester.pump();
    }
    expect(life(tester, 0), '17');
    // Die laufende Änderung steht kurz über der Zahl, dann geht sie.
    expect(find.text('−3'), findsOneWidget);
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('−3'), findsNothing);
    expect(counter.current.log.single.delta, -3);

    await tester.longPress(inPanel(1, Icons.add));
    await tester.pump();
    expect(life(tester, 1), '30');
    expect(find.text('+10'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leben-zurueck')));
    await tester.pump();
    expect(life(tester, 1), '20');
    await tester.tap(find.byKey(const ValueKey('leben-zurueck')));
    await tester.pump();
    expect(life(tester, 0), '20');
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('leben-zurueck'))).onPressed, isNull);
    await tester.pump(const Duration(seconds: 3));

    // Der Stand liegt auf dem Gerät: Ein neu geöffneter Zähler kennt ihn.
    await tester.tap(inPanel(1, Icons.remove));
    await tester.pump(const Duration(seconds: 3));
    expect(LifeCounter(db).current.players.map((p) => p.life), [20, 19]);

    await tester.pumpWidget(const SizedBox());
    expect(KeepAwake.active, isFalse);
  });

  testWidgets('EDH zu viert: Marken und Commander-Schaden im Blatt des Spielers', (tester) async {
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 4);
    await open(tester, counter);
    for (var i = 0; i < 4; i++) {
      expect(life(tester, i), '40', reason: 'Spieler ${i + 1}');
    }
    await tester.tap(find.byKey(const ValueKey('leben-marken-0')));
    await tester.pumpAndSettle();
    expect(find.text('Commander-Schaden'), findsOneWidget);
    expect(find.text('Von Spieler 1'), findsNothing, reason: 'der eigene Commander steht nicht zur Wahl');
    expect(find.text('Von Spieler 3'), findsOneWidget);
    // Jeder Mitspieler steht mit seiner Farbe da; wann man verliert, steht
    // an der Zeile, nicht als Text unter der Gruppe.
    expect(
      tester.widgetList<LifeColorDot>(find.byType(LifeColorDot)).map((d) => d.color),
      [for (var i = 1; i < 4; i++) counter.current.players[i].color],
    );
    expect(find.text('Ab 10 verloren'), findsOneWidget);
    expect(find.textContaining('Giftmarken'), findsNothing);
    // Name und Farbe ändert man am Namen auf dem Feld, nicht hier.
    expect(find.byKey(const ValueKey('leben-name')), findsNothing);

    await step(tester, 'leben-commander-2', times: 3);
    expect(counter.current.players[0].commander, {2: 3});
    expect(counter.current.players[0].life, 37, reason: 'Commander-Schaden kostet zugleich Leben');
    await step(tester, 'leben-commander-2', up: false);
    expect(counter.current.players[0].life, 38);

    await step(tester, 'leben-marke-poison', times: 2);
    // Die Commander-Steuer steigt je Wirken um zwei.
    await step(tester, 'leben-marke-tax');
    expect(counter.current.players[0].mark(LifeMark.poison), 2);
    expect(counter.current.players[0].mark(LifeMark.tax), 2);

    await closeSheet(tester);
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), 'Anna');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    expect(life(tester, 0), '38');
    expect(find.text('Anna'), findsOneWidget);
    expect(find.text('Commander 2'), findsOneWidget);
    expect(find.text('Gift 2'), findsOneWidget);
    expect(find.text('Steuer 2'), findsOneWidget);
    expect(find.text('Verloren'), findsNothing);

    // Der Name steht auch bei den anderen, wo es um ihren Commander geht.
    await tester.tap(find.byKey(const ValueKey('leben-marken-1')));
    await tester.pumpAndSettle();
    expect(find.text('Von Anna'), findsOneWidget);
    await step(tester, 'leben-commander-0', times: 21);
    await closeSheet(tester);
    expect(life(tester, 1), '19');
    expect(find.text('Commander 21'), findsOneWidget);
    expect(find.text('Verloren'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Ohne Commander gibt es weder Commander-Schaden noch Steuer', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    await tester.tap(find.byKey(const ValueKey('leben-marken-0')));
    await tester.pumpAndSettle();
    expect(find.text('Commander-Schaden'), findsNothing);
    expect(find.text('Commander-Steuer'), findsNothing);
    for (final label in ['Gift', 'Energie', 'Erfahrung', 'Verstrahlung']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('Neues Spiel: Das Format stellt Spieler und Startleben ein', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    await tester.tap(inPanel(0, Icons.remove));
    await tester.pump(const Duration(seconds: 3));

    await menu(tester, 'Neues Spiel');
    expect(find.text('Der Stand des laufenden Spiels wird verworfen.'), findsOneWidget);
    await tester.tap(find.byTooltip('Format').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'EDH'));
    await tester.pumpAndSettle();
    expect(find.text('Ab 21 Schaden durch denselben Commander verloren'), findsOneWidget);
    expect(find.descendant(of: find.byType(GroupStepper), matching: find.text('4')), findsOneWidget);
    expect(find.descendant(of: find.byTooltip('Startleben'), matching: find.text('40')), findsOneWidget);
    // Bis zum Knopf bleibt das laufende Spiel, wie es ist.
    expect(counter.current.players.map((p) => p.life), [19, 20]);

    await tester.tap(find.byKey(const ValueKey('leben-beginnen')));
    await tester.pumpAndSettle();
    expect(counter.current.format, LifeFormat.edh);
    expect(find.byKey(const ValueKey('leben-feld-3')), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      expect(life(tester, i), '40');
    }

    // Brawl: zu viert 30, zu zweit 25; von Hand gewählt bleibt gewählt.
    await menu(tester, 'Neues Spiel');
    expect(find.text('Der Stand des laufenden Spiels wird verworfen.'), findsNothing);
    await tester.tap(find.byTooltip('Format').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Brawl'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byTooltip('Startleben'), matching: find.text('30')), findsOneWidget);
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pump();
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byTooltip('Startleben'), matching: find.text('25')), findsOneWidget);
    await tester.tap(find.byTooltip('Startleben'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, '40'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eine mehr'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byTooltip('Startleben'), matching: find.text('40')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leben-beginnen')));
    await tester.pumpAndSettle();
    expect(counter.current.format, LifeFormat.brawl);
    expect(counter.current.players.map((p) => p.life), [40, 40, 40]);
  });

  testWidgets('Yu-Gi-Oh: Betrag eintippen, abziehen, dazuzählen, halbieren', (tester) async {
    final counter = LifeCounter(db)..show(Game.yugioh);
    await open(tester, counter);
    expect(life(tester, 0), '8000');
    expect(life(tester, 1), '8000');
    expect(find.text('Du'), findsOneWidget);
    expect(find.text('Gegner'), findsOneWidget);
    expect(find.text('Betrag eintippen'), findsOneWidget);
    InkWell button(String key) => tester.widget<InkWell>(find.byKey(ValueKey(key)));
    // Ohne Betrag gibt es nichts abzuziehen.
    expect(button('leben-minus-1').onTap, isNull);
    expect(button('leben-plus-1').onTap, isNull);
    expect(button('leben-halb-1').onTap, isNotNull);

    Future<void> type(List<String> keys) async {
      for (final k in keys) {
        await tester.tap(find.byKey(ValueKey('leben-taste-$k')));
      }
      await tester.pump();
    }

    // Eine Null vorweg zählt nicht.
    await type(['00', '0']);
    expect(find.byKey(const ValueKey('leben-eingabe')), findsNothing);
    await type(['1', '5', '9']);
    await tester.tap(find.byKey(const ValueKey('leben-ziffer-weg')));
    await tester.pump();
    await type(['00']);
    expect(tester.widget<Text>(find.byKey(const ValueKey('leben-eingabe'))).data, '1500');

    await tester.tap(find.byKey(const ValueKey('leben-minus-1')));
    await tester.pump();
    expect(life(tester, 1), '6500');
    expect(find.text('−1500'), findsOneWidget);
    expect(find.text('Betrag eintippen'), findsOneWidget, reason: 'die Eingabe ist wieder leer');

    await type(['5', '00']);
    await tester.tap(find.byKey(const ValueKey('leben-plus-0')));
    await tester.pump();
    expect(life(tester, 0), '8500');

    await tester.tap(find.byKey(const ValueKey('leben-halb-1')));
    await tester.pump();
    expect(life(tester, 1), '3250');

    // Mehr als da ist: Die Life Points enden bei null.
    await type(['9', '000']);
    await tester.tap(find.byKey(const ValueKey('leben-minus-1')));
    await tester.pump();
    expect(life(tester, 1), '0');
    // Erst steht kurz die Änderung über der Zahl, danach der Hinweis.
    expect(find.text('−3250'), findsOneWidget);
    expect(find.text('Verloren'), findsNothing);
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Verloren'), findsOneWidget);
    expect(button('leben-halb-1').onTap, isNull);

    await tester.tap(find.byKey(const ValueKey('leben-zurueck')));
    await tester.pump();
    expect(life(tester, 1), '3250');
    expect(find.text('Verloren'), findsNothing);

    // Höchstens sechs Ziffern.
    await type(['9', '000', '000']);
    expect(tester.widget<Text>(find.byKey(const ValueKey('leben-eingabe'))).data, '9000');
    // Langes Drücken leert die Eingabe.
    await tester.longPress(find.byKey(const ValueKey('leben-ziffer-weg')));
    await tester.pump();
    expect(find.byKey(const ValueKey('leben-eingabe')), findsNothing);

    await menu(tester, 'Verlauf');
    expect(find.text('20:00 · Life Points −1500'), findsOneWidget);
    expect(find.text('20:00 · Life Points +500'), findsOneWidget);
    expect(find.text('20:00 · Life Points −3250'), findsOneWidget);
    await closeSheet(tester);

    await menu(tester, 'Neues Spiel');
    expect(find.text('Spieler'), findsNothing, reason: 'Yu-Gi-Oh spielt zu zweit');
    expect(find.text('Startleben'), findsNothing);
    await tester.tap(find.byTooltip('Format').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Speed Duel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leben-beginnen')));
    await tester.pumpAndSettle();
    expect(life(tester, 0), '4000');
    expect(life(tester, 1), '4000');
  });

  testWidgets('Würfel, Münze und Los zeigen ihr Ergebnis, Yu-Gi-Oh hat dazu einen Zähler', (tester) async {
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 4);
    await open(tester, counter, random: Random(7));
    final same = Random(7);
    String result() => tester.widget<Text>(find.byKey(const ValueKey('leben-ergebnis'))).data!;

    await tester.tap(find.byKey(const ValueKey('leben-wuerfel')));
    await tester.pumpAndSettle();
    expect(find.text('Hier steht gleich das Ergebnis.'), findsOneWidget);
    expect(find.byKey(const ValueKey('leben-zaehler')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('leben-w6')));
    await tester.pumpAndSettle();
    expect(result(), '${same.nextInt(6) + 1}');
    await tester.tap(find.byKey(const ValueKey('leben-w20')));
    await tester.pumpAndSettle();
    expect(result(), '${same.nextInt(20) + 1}');
    await tester.tap(find.byKey(const ValueKey('leben-muenze')));
    await tester.pumpAndSettle();
    expect(result(), same.nextBool() ? 'Kopf' : 'Zahl');
    await tester.tap(find.byKey(const ValueKey('leben-los')));
    await tester.pumpAndSettle();
    expect(result(), 'Spieler ${same.nextInt(4) + 1}');
    expect(find.text('Es beginnt'), findsOneWidget);
    await closeSheet(tester);

    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    await tester.tap(find.byKey(const ValueKey('leben-wuerfel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leben-w20')), findsNothing);
    await step(tester, 'leben-zaehler', times: 2);
    expect(counter.current.counter, 2);
    expect(LifeCounter(db).of(Game.yugioh).counter, 2);
  });

  testWidgets('Beide Spiele: Der Chip über den Feldern wechselt, jedes behält seinen Stand', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    expect(find.text('Lebenspunkte'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('leben-spiel')), matching: find.text('Magic')), findsOneWidget);
    await tester.tap(inPanel(0, Icons.remove));
    await tester.pump(const Duration(seconds: 3));

    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    expect(find.byKey(const ValueKey('leben-taste-7')), findsOneWidget);
    expect(life(tester, 0), '8000');
    expect(find.byKey(const ValueKey('leben-spieler')), findsNothing, reason: 'Yu-Gi-Oh spielt zu zweit');
    expect(find.descendant(of: find.byKey(const ValueKey('leben-format')), matching: find.text('Duell')), findsOneWidget);
    // Rückgängig gilt dem Spiel, das vorn ist.
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('leben-zurueck'))).onPressed, isNull);

    await chip(tester, 'leben-spiel', 'Magic');
    expect(life(tester, 0), '19');
    expect(LifeCounter(db).game, Game.magic);
  });

  testWidgets('Nur ein Spiel gewählt: keine Wahl des Spiels, das Format bleibt wählbar', (tester) async {
    activeGames = const [Game.yugioh];
    final counter = LifeCounter(db);
    await open(tester, counter);
    expect(find.byKey(const ValueKey('leben-spiel')), findsNothing);
    expect(find.text('Lebenspunkte'), findsOneWidget);
    expect(find.byKey(const ValueKey('leben-taste-7')), findsOneWidget);
    await chip(tester, 'leben-format', 'Speed Duel');
    expect(life(tester, 0), '4000');
  });

  testWidgets('Format über den Feldern: sofort, solange nichts geschehen ist, sonst mit Rückfrage', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    expect(find.descendant(of: find.byKey(const ValueKey('leben-format')), matching: find.text('Klassisch')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('leben-spieler')), matching: find.text('2 Spieler')), findsOneWidget);

    // Nichts geschehen: EDH beginnt gleich, zu viert mit 40 Leben.
    await chip(tester, 'leben-format', 'EDH');
    expect(find.text('Neues Spiel beginnen?'), findsNothing);
    expect(counter.current.format, LifeFormat.edh);
    expect(find.byKey(const ValueKey('leben-feld-3')), findsOneWidget);
    expect(life(tester, 0), '40');
    expect(find.descendant(of: find.byKey(const ValueKey('leben-spieler')), matching: find.text('4 Spieler')), findsOneWidget);

    // Im laufenden Spiel fragt die App.
    await tester.tap(inPanel(0, Icons.remove));
    await tester.pump(const Duration(seconds: 3));
    await chip(tester, 'leben-format', 'Brawl');
    expect(find.text('Neues Spiel beginnen?'), findsOneWidget);
    expect(find.textContaining('Mit Brawl beginnt ein neues Spiel.'), findsOneWidget);
    await tester.tap(find.text('Weiterspielen'));
    await tester.pumpAndSettle();
    expect(counter.current.format, LifeFormat.edh);
    expect(life(tester, 0), '39');

    await chip(tester, 'leben-format', 'Klassisch');
    await tester.tap(find.widgetWithText(FilledButton, 'Neues Spiel'));
    await tester.pumpAndSettle();
    expect(counter.current.format, LifeFormat.classic);
    // EDH saß zu viert wie üblich: Klassisch beginnt wieder zu zweit.
    expect(counter.current.players.map((p) => p.life), [20, 20]);
  });

  testWidgets('Spieler über den Feldern: mehr und weniger, ohne neu zu beginnen', (tester) async {
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 4);
    await open(tester, counter);
    await tester.tap(inPanel(0, Icons.remove));
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(inPanel(3, Icons.add));
    await tester.pump(const Duration(seconds: 3));

    await chip(tester, 'leben-spieler', '5 Spieler');
    expect(find.byKey(const ValueKey('leben-feld-4')), findsOneWidget);
    expect([for (var i = 0; i < 5; i++) life(tester, i)], ['39', '40', '40', '41', '40']);
    expect(counter.current.log, hasLength(2), reason: 'der Verlauf bleibt');

    // Weniger: Der letzte Platz geht, die anderen behalten ihren Stand.
    await chip(tester, 'leben-spieler', '3 Spieler');
    expect(find.byKey(const ValueKey('leben-feld-3')), findsNothing);
    expect([for (var i = 0; i < 3; i++) life(tester, i)], ['39', '40', '40']);
    expect(counter.current.log, hasLength(1), reason: 'was am gegangenen Spieler hing, geht mit');
    expect(LifeCounter(db).current.players, hasLength(3), reason: 'gespeichert');
  });

  testWidgets('Name: Ein Tippen auf den Namen ändert ihn, bei Magic und bei Yu-Gi-Oh', (tester) async {
    final counter = LifeCounter(db);
    await open(tester, counter);
    expect(tester.getSize(find.byKey(const ValueKey('leben-name-0'))).height, greaterThanOrEqualTo(44));
    await tester.tap(find.byKey(const ValueKey('leben-name-1')));
    await tester.pumpAndSettle();
    expect(find.text('Name und Farbe'), findsOneWidget);
    expect(find.text('Spieler 2'), findsNWidgets(2), reason: 'im Feld und als Hinweis im leeren Eingabefeld');
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), ' Mara ');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Mara'), findsOneWidget);
    expect(counter.current.players[1].name, 'Mara');
    expect(life(tester, 1), '20', reason: 'der Name tippt nicht aufs Leben');
    expect(counter.current.untouched, isTrue);

    // Abbrechen lässt den Namen, ein leerer Name heißt wieder wie der Platz.
    await tester.tap(find.byKey(const ValueKey('leben-name-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), 'Falsch');
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(counter.current.players[1].name, 'Mara');
    await tester.tap(find.byKey(const ValueKey('leben-name-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Spieler 2'), findsOneWidget);

    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await tester.pumpAndSettle();
    // Die Tastatur nimmt die untere Hälfte: Die Felder dahinter bleiben, wie
    // sie sind (in 1.31.1 vor der Veröffentlichung liefen sie über).
    final before = tester.getSize(find.byKey(const ValueKey('leben-0')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const ValueKey('leben-0'))), before);
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), 'Stove');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Stove'), findsOneWidget);
    expect(find.text('Du'), findsNothing);
    expect(LifeCounter(db).of(Game.yugioh).players[0].name, 'Stove');
  });

  testWidgets('Farbe: Jedes Feld trägt die Farbe seines Spielers, im Dialog des Namens wählt man sie',
      (tester) async {
    final counter = LifeCounter(db, random: Random(3));
    await open(tester, counter);
    Color panel(int player) => tester
        .widget<Material>(
          find.descendant(of: find.byKey(ValueKey('leben-feld-$player')), matching: find.byType(Material)).first,
        )
        .color!;
    Color nameColor(String name) => tester.widget<Text>(find.text(name)).style!.color!;
    LifeColor of(int player) => counter.current.players[player].color;
    final first = of(0), second = of(1);
    expect(first, isNot(second));
    expect(panel(0), first.look(Brightness.light).panel);
    expect(panel(1), second.look(Brightness.light).panel);
    // Was man antippt, steht im dunklen Ton der Farbe, nicht im Grün der App.
    expect(nameColor('Spieler 1'), first.look(Brightness.light).ink);
    expect(tester.widget<Icon>(inPanel(1, Icons.add)).color, second.look(Brightness.light).ink);

    // Der Dialog zeigt acht Farben, die eigene mit Haken, jede 44 Punkt groß.
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await tester.pumpAndSettle();
    Finder dot(LifeColor c) => find.byKey(ValueKey('leben-farbe-${c.name}'));
    for (final c in LifeColor.values) {
      expect(tester.getSize(dot(c)), const Size(44, 44), reason: c.name);
      expect(
        tester.widget<LifeColorDot>(find.descendant(of: dot(c), matching: find.byType(LifeColorDot))).checked,
        c == first,
        reason: c.name,
      );
    }
    expect(find.bySemanticsLabel('Violett'), findsOneWidget);
    // Eine freie Farbe wählen: Sie gilt erst mit „Speichern“.
    final free = LifeColor.values.firstWhere((c) => c != first && c != second);
    await tester.tap(dot(free));
    await tester.pumpAndSettle();
    expect(tester.widget<LifeColorDot>(find.descendant(of: dot(free), matching: find.byType(LifeColorDot))).checked,
        isTrue);
    expect(of(0), first);
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(of(0), free);
    expect(panel(0), free.look(Brightness.light).panel);
    expect(counter.current.players[0].colorPicked, isTrue);
    expect(counter.current.untouched, isTrue, reason: 'die Farbe ist kein Zug im Spiel');

    // Abbrechen lässt die Farbe. Die Farbe des Mitspielers zu wählen, tauscht.
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await tester.pumpAndSettle();
    await tester.tap(dot(second));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(of(0), free);
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await tester.pumpAndSettle();
    await tester.tap(dot(second));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect([of(0), of(1)], [second, free]);
    expect(panel(1), free.look(Brightness.light).panel);
    // Nur den Namen zu ändern, lässt eine geloste Farbe gelost.
    await tester.tap(find.byKey(const ValueKey('leben-name-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('leben-name-feld')), 'Ben');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(counter.current.players[1].colorPicked, isFalse);
    expect(LifeCounter(db).current.players.map((p) => p.color), [second, free], reason: 'gespeichert');

    // Bei Yu-Gi-Oh ebenso, und im Verlauf steht der Punkt in der Farbe.
    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    final duel = counter.current.players;
    expect(
      tester.widget<Material>(find.ancestor(of: find.text('Du'), matching: find.byType(Material)).first).color,
      duel[0].color.look(Brightness.light).panel,
    );
    await tester.tap(find.byKey(const ValueKey('leben-name-1')));
    await tester.pumpAndSettle();
    final other = LifeColor.values.firstWhere((c) => c != duel[0].color && c != duel[1].color);
    await tester.tap(dot(other));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(counter.current.players[1].color, other);
    await tester.tap(find.byKey(const ValueKey('leben-taste-5')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('leben-minus-1')));
    await tester.pumpAndSettle();
    expect(life(tester, 1), '7995');
    await menu(tester, 'Verlauf');
    expect(find.text('Verlauf'), findsOneWidget);
    expect(tester.widget<LifeColorDot>(find.byType(LifeColorDot)).color, other);
    expect(tester.takeException(), isNull);
  });

  test('Farbe: Schrift und Zeichen sind auf jeder Fläche gut lesbar, hell wie dunkel', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final s = theme.colorScheme;
      final panels = <Color>{};
      for (final c in LifeColor.values) {
        final look = c.look(theme.brightness);
        panels.add(look.panel);
        final where = '${c.name}, ${theme.brightness.name}';
        // Name, Plus, Minus, Marken.
        expect(contrast(look.ink, look.panel), greaterThanOrEqualTo(4.5), reason: where);
        // Die Zahl, und grau, wenn der Spieler verloren hat.
        expect(contrast(s.onSurface, look.panel), greaterThanOrEqualTo(7), reason: where);
        expect(contrast(s.onSurfaceVariant, look.panel), greaterThanOrEqualTo(4.5), reason: where);
      }
      expect(panels, hasLength(LifeColor.values.length));
    }
  });

  testWidgets('Englisch: Die Seite spricht Englisch', (tester) async {
    appLanguage = AppLanguage.en;
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 3);
    await open(tester, counter);
    expect(find.text('Player 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leben-marken-0')));
    await tester.pumpAndSettle();
    for (final label in ['Commander damage', 'From Player 2', 'Poison', 'Commander tax', 'Rad']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Auf jedem Feld und als Überschrift im Blatt.
    expect(find.text('Counters'), findsNWidgets(4));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('New game'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    await tester.tapAt(const Offset(10, 400));
    await tester.pumpAndSettle();
    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Opponent'), findsOneWidget);
    expect(find.text('Type an amount'), findsOneWidget);
  });

  testWidgets('Kleines Handy: sechs Spieler und der Rechner passen, Tippflächen ab 44 Punkt', (tester) async {
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 6);
    counter.apply((g) {
      for (var i = 0; i < 6; i++) {
        g.players[i].name = 'Ein langer Name ${i + 1}';
        g.change(i, -12345, now: now);
        g.mark(i, LifeMark.poison, 10, now: now);
        g.mark(i, LifeMark.tax, 8, now: now);
        g.mark(i, LifeMark.rad, 3, now: now);
        g.commanderHit(i, (i + 1) % 6, 21, now: now);
      }
    });
    await open(tester, counter, size: const Size(320, 568));
    expect(find.byKey(const ValueKey('leben-feld-5')), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      final marks = tester.getSize(find.byKey(ValueKey('leben-marken-$i')));
      expect(marks.shortestSide, greaterThanOrEqualTo(44), reason: 'Marken von Spieler ${i + 1}');
      final name = tester.getSize(find.byKey(ValueKey('leben-name-$i')));
      expect(name.shortestSide, greaterThanOrEqualTo(44), reason: 'Name von Spieler ${i + 1}');
    }
    for (final key in ['leben-spiel', 'leben-format', 'leben-spieler']) {
      expect(tester.getSize(find.byKey(ValueKey(key))).height, greaterThanOrEqualTo(44), reason: key);
    }
    for (final count in [5, 4, 3, 2]) {
      counter.start(LifeFormat.edh, players: count);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('leben-feld-${count - 1}')), findsOneWidget);
      expect(find.byKey(ValueKey('leben-feld-$count')), findsNothing);
    }

    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    for (final key in [
      'leben-minus-0', 'leben-plus-0', 'leben-halb-0', 'leben-taste-7', 'leben-taste-000', 'leben-ziffer-weg', //
      'leben-zurueck', 'leben-wuerfel', 'leben-name-0', 'leben-name-1', 'leben-format',
    ]) {
      expect(tester.getSize(find.byKey(ValueKey(key))).shortestSide, greaterThanOrEqualTo(44), reason: key);
    }
    for (final k in ['9', '9', '9', '9', '9', '9']) {
      await tester.tap(find.byKey(ValueKey('leben-taste-$k')));
    }
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('leben-plus-0')));
    await tester.pumpAndSettle();
    expect(life(tester, 0), '1007999');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Doppelt so große Schrift auf dem kleinen Handy: nichts läuft über', (tester) async {
    final counter = LifeCounter(db)..start(LifeFormat.edh, players: 6);
    counter.apply((g) {
      g.players[0].name = 'Ein langer Name';
      g.change(0, -41, now: now);
      g.mark(0, LifeMark.poison, 10, now: now);
      g.mark(0, LifeMark.experience, 4, now: now);
      g.commanderHit(1, 0, 21, now: now);
    });
    await open(tester, counter, size: const Size(320, 568), textScale: 2);
    expect(find.text('Verloren'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('leben-marken-0')));
    await tester.pumpAndSettle();
    expect(find.text('Commander-Schaden'), findsOneWidget);
    await closeSheet(tester);
    await menu(tester, 'Neues Spiel');
    expect(find.byKey(const ValueKey('leben-beginnen')), findsOneWidget);
    await closeSheet(tester);
    await tester.tap(find.byKey(const ValueKey('leben-wuerfel')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('leben-los')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leben-los')));
    await tester.pumpAndSettle();
    expect(find.text('Es beginnt'), findsOneWidget);
    await closeSheet(tester);

    await chip(tester, 'leben-spiel', 'Yu-Gi-Oh');
    for (final k in ['9', '9', '9', '000']) {
      await tester.tap(find.byKey(ValueKey('leben-taste-$k')));
    }
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('leben-plus-1')));
    await tester.pumpAndSettle();
    expect(life(tester, 1), '1007000');
    await tester.pump(const Duration(seconds: 3));
  });

  group('aus den Decks', () {
    late TradeStore trade;
    late CardLookup lookup;
    late ScanSession library;

    setUp(() {
      lookup = CardLookup(db, api: ApiClient());
      library = ScanSession(db, lookup.cardmarket);
      trade = TradeStore(db, lookup.cardmarket, library);
    });

    Future<void> decks(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: DecksScreen(store: trade, lookup: lookup, session: library, cardmarket: CardmarketNavigator()),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> countFromDeck(WidgetTester tester, String deck) async {
      await tester.tap(find.text(deck));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('deck-lebenspunkte')));
      await tester.pumpAndSettle();
    }

    testWidgets('Das Symbol oben im Reiter Decks öffnet den Zähler', (tester) async {
      await decks(tester);
      await tester.tap(find.byTooltip('Lebenspunkte'));
      await tester.pumpAndSettle();
      expect(find.byType(LifeCounterScreen), findsOneWidget);
      expect(life(tester, 0), '20');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(LifeCounterScreen), findsNothing);
    });

    testWidgets('Aus einem Deck zählt er im Format des Decks', (tester) async {
      trade.createDeck(Game.magic, 'Atraxa', const [(1, 'Sol Ring')], format: 'commander');
      trade.createDeck(Game.yugioh, 'Blitz', const [(3, 'Bone Archfiend')], format: 'speed');
      await decks(tester);
      await countFromDeck(tester, 'Atraxa');
      expect(find.byType(LifeCounterScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('leben-feld-3')), findsOneWidget, reason: 'EDH beginnt zu viert');
      expect(life(tester, 0), '40');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await countFromDeck(tester, 'Blitz');
      expect(find.byKey(const ValueKey('leben-taste-7')), findsOneWidget);
      expect(life(tester, 0), '4000');
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Der Zähler steht als Symbol neben der Probehand, nicht im Menü.
      expect(tester.getSize(find.byKey(const ValueKey('deck-lebenspunkte'))).shortestSide, greaterThanOrEqualTo(44));
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Liste einfügen'), findsOneWidget);
      expect(find.text('Lebenspunkte zählen'), findsNothing);
    });

    testWidgets('Läuft noch ein Spiel in einem anderen Format, fragt die App', (tester) async {
      LifeCounter(db).apply((g) => g.change(0, -4, now: now));
      trade.createDeck(Game.magic, 'Atraxa', const [(1, 'Sol Ring')], format: 'commander');
      await decks(tester);
      await countFromDeck(tester, 'Atraxa');
      expect(find.text('Neues Spiel beginnen?'), findsOneWidget);
      expect(find.textContaining('Format Klassisch'), findsOneWidget);
      await tester.tap(find.text('Weiterspielen'));
      await tester.pumpAndSettle();
      expect(life(tester, 0), '16');
      expect(find.byKey(const ValueKey('leben-feld-2')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Lebenspunkte zählen'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Neues Spiel'));
      await tester.pumpAndSettle();
      expect(life(tester, 0), '40');
      expect(find.byKey(const ValueKey('leben-feld-3')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Dasselbe Format: Das laufende Spiel geht ohne Frage weiter.
      LifeCounter(db).apply((g) => g.change(0, -5, now: now));
      await tester.tap(find.byTooltip('Lebenspunkte zählen'));
      await tester.pumpAndSettle();
      expect(find.text('Neues Spiel beginnen?'), findsNothing);
      expect(life(tester, 0), '35');
    });
  });
}
