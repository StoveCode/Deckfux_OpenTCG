// Sichttest für den Preisalarm: die Meldung beim Öffnen, die Seite
// „Preisalarme“, das Blatt an der Karte, die Zeile in der Bibliothek und die
// Suche nach einer Karte für den Alarm. Preise und Bilder kommen aus dem
// Netz. An jeder Station wartet der Test, damit von außen ein Bildschirmfoto
// gemacht werden kann (iOS-Simulator: `xcrun simctl io <gerät> screenshot`,
// Android-Emulator: `adb exec-out screencap -p`).
//
//   flutter test integration_test/preisalarm_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=yugioh] [--dart-define=DUNKEL=true]
//       [--dart-define=GERAET=echt]
//
// Mit GERAET=echt fragt das Gerät selbst nach den Mitteilungen (die Rückfrage
// des Systems beantwortet man von außen) und zeigt am Ende eine echte
// Mitteilung. Ohne die Angabe schreibt eine Attrappe nur mit.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/alerts/alert_service.dart';
import 'package:tcg_collector/alerts/alerts_screen.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Die Spiele, die beim ersten Start gewählt werden: `beide` oder `yugioh`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'beide');
const dunkel = bool.fromEnvironment('DUNKEL');
const echt = String.fromEnvironment('GERAET') == 'echt';

/// Schreibt mit, statt zu fragen oder zu melden.
class Attrappe extends AlertDevice {
  bool erlaubt = false;
  int gefragt = 0;
  final List<List<PriceAlert>> gezeigt = [];

  @override
  Future<bool> allowed() async => erlaubt;

  @override
  Future<bool> ask() async {
    gefragt++;
    return erlaubt = true;
  }

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<void> show(List<PriceAlert> hits) async => gezeigt.add(hits);

  @override
  Future<void> schedule(bool on) async {}

  @override
  Future<bool> launchedFromNotification() async => false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Preisalarm: Meldung, Seite, Blatt, Bibliothek, Suche', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/preisalarm.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    if (dunkel) db.setMeta('theme_mode', 'dark');

    // Die Preisdatei von Cardmarket kommt vorab, danach lädt die App sie
    // nicht noch einmal: So bleiben die Preise stehen, die hier dazukommen.
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);
    void preis(CardCandidate card, double trend) => db.db.execute(
          'INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, trend],
        );

    // Die Nummern gibt es bei Cardmarket nicht.
    const scryfall = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    const ash = CardCandidate(game: Game.yugioh, name: 'Ash Blossom & Joyous Spring', setName: 'Maximum Crisis', setCode: 'MACR-EN036', cardmarketId: 990000001, imageUrl: '$ygo/14558128.jpg');
    const blue = CardCandidate(game: Game.yugioh, name: 'Blue-Eyes White Dragon', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN001', cardmarketId: 990000002, imageUrl: '$ygo/89631139.jpg');
    const magier = CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg');
    const veiler = CardCandidate(game: Game.yugioh, name: 'Effect Veiler', setName: 'Duelist Revolution', setCode: 'DREV-EN002', cardmarketId: 990000004, imageUrl: '$ygo/97268402.jpg');
    const bolt = CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2011', setCode: 'M11', collectorNumber: '149', cardmarketId: 990000011, imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg');
    final lib = ScanSession(db, cm);
    for (final (card, quantity, trend) in [
      (ash, 3, 5.2),
      (blue, 1, 38.0),
      (magier, 2, 12.4),
      (veiler, 3, 1.5),
      if (!nurYgo) (bolt, 4, 1.4),
    ]) {
      preis(card, trend);
      lib.add(card, quantity: quantity);
    }

    // Drei Alarme warten schon. Einer davon erreicht gleich beim Öffnen
    // seinen Wunschpreis, weil der Preis seit gestern gestiegen ist.
    final vorher = PriceAlerts(db);
    vorher.put(ash, target: 6, current: 5.2);
    vorher.put(blue, target: 30, current: 38);
    vorher.put(veiler, target: 2.5, current: 1.5);
    if (!nurYgo) vorher.put(bolt, target: 1, current: 1.4);
    vorher.dispose();
    preis(ash, 6.5);

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> warte([int schritte = 6]) async {
      for (var i = 0; i < schritte; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await warte();
    }

    /// Schließt das oberste Blatt über sein Kreuz.
    Future<void> zu() async {
      await tester.tap(find.byIcon(Icons.close).hitTestable().last);
      await warte();
    }

    final feld = find.descendant(of: find.byKey(const ValueKey('alarm-wunschpreis')), matching: find.byType(TextField));

    // Erster Start: Sprache, dann Spiele. Danach lädt die App die Preise und
    // meldet den erreichten Alarm mit einer Zeile unten.
    final attrappe = Attrappe();
    final AlertDevice geraet = echt ? SystemAlertDevice() : attrappe;
    await tester.pumpWidget(TcgCollectorApp(db: db, alertDevice: geraet));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    final ansehen = find.text(tr('Ansehen', 'View'));
    for (var i = 0; i < 450 && ansehen.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining(tr('Preisalarm: Ash Blossom', 'Price alert: Ash Blossom')), findsOneWidget);
    if (!echt) expect(attrappe.gefragt, 0, reason: 'der Start fragt nicht nach Mitteilungen');
    await station('meldung', seconds: 4);

    // „Ansehen“ führt zur Seite: oben das Erreichte, darunter, was wartet.
    await tap(ansehen);
    expect(find.byType(AlertsScreen), findsOneWidget);
    expect(find.text(tr('Erreicht', 'Reached')), findsOneWidget);
    expect(find.text(tr('Wartet', 'Waiting')), findsOneWidget);
    await station('seite', seconds: 8);

    await tap(find.text('Ash Blossom & Joyous Spring'));
    expect(find.byKey(const ValueKey('alarm-erreicht')), findsOneWidget);
    await station('blatt-erreicht', seconds: 5);
    await zu();

    await tap(find.text('Blue-Eyes White Dragon'));
    expect(find.text(tr('Alarm ändern', 'Update alert')), findsOneWidget);
    await station('blatt-wartet', seconds: 5);
    await zu();

    // Zurück: Der Handel liegt darunter, mit der Glocke oben.
    await tap(find.byType(BackButton));
    expect(find.byKey(const ValueKey('alarme-oeffnen')), findsOneWidget);
    await station('handel', seconds: 4);

    // In der Bibliothek hat jede Karte die Zeile „Preisalarm“.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await tap(find.text('Dark Magician'));
    final zeile = find.byKey(ValueKey('alarm-zeile-${lib.entries.firstWhere((e) => e.card.name == 'Dark Magician').id}'));
    await tester.ensureVisible(zeile);
    await warte(3);
    expect(find.descendant(of: zeile, matching: find.text(tr('Aus', 'Off'))), findsOneWidget);
    await station('bibliothek-zeile', seconds: 5);
    await tap(zeile);
    await tester.enterText(feld, '15');
    await warte(3);
    await station('blatt-neu', seconds: 5);
    await tester.tap(find.byKey(const ValueKey('alarm-stellen')));
    // Am echten Gerät steht jetzt die Rückfrage des Systems davor. Das Blatt
    // schließt sich erst, wenn sie von außen beantwortet ist.
    await station('frage', seconds: echt ? 6 : 2);
    final offen = find.byKey(const ValueKey('alarm-stellen'));
    for (var i = 0; i < 900 && offen.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await warte();
    if (!echt) expect(attrappe.gefragt, 1, reason: 'der erste gestellte Alarm fragt');
    await tester.ensureVisible(zeile);
    await warte(3);
    expect(find.descendant(of: zeile, matching: find.textContaining('15')), findsOneWidget);
    await station('bibliothek-zeile-gestellt', seconds: 4);
    await zu();

    // Über die Glocke im Handel und das Plus sucht man eine Karte, die man
    // nicht besitzt.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Handel', 'Trade'))));
    await tap(find.byKey(const ValueKey('alarme-oeffnen')));
    await station('seite-vier', seconds: 4);
    await tap(find.byKey(const ValueKey('alarm-neu')));
    await station('suche', seconds: 3);
    if (!nurYgo) await tap(find.text(Game.yugioh.label));
    await tester.enterText(find.byType(TextField).first, 'Stardust Dragon');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final knopf = find.byTooltip(tr('Preisalarm stellen', 'Set price alert'));
    for (var i = 0; i < 100 && knopf.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await warte(8);
    await station('suche-versionen', seconds: 6);
    final waehlbar = find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tr('Preisalarm stellen', 'Set price alert') && w.onPressed != null);
    await tap(waehlbar);
    await station('blatt-suche', seconds: 5);
    await tester.enterText(feld, '1');
    await warte(3);
    await station('blatt-suche-wunsch', seconds: 4);
    await tester.tap(find.byKey(const ValueKey('alarm-stellen')));
    await warte(10);
    expect(find.byType(AlertsScreen), findsOneWidget);
    await station('seite-danach', seconds: 6);

    if (echt) {
      // Eine echte Mitteilung, wie sie der Lauf im Hintergrund schickt. Wer
      // sie von außen antippt, landet auf der Seite „Preisalarme“.
      await tap(find.byType(BackButton));
      await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
      expect(find.byType(AlertsScreen), findsNothing);
      final alarme = PriceAlerts(db);
      // ignore: avoid_print
      print('ERLAUBT ${await geraet.allowed()}');
      await geraet.show(alarme.reached);
      alarme.dispose();
      await station('mitteilung', seconds: 4);
      final seite = find.byType(AlertsScreen);
      for (var i = 0; i < 600 && seite.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(seite, findsOneWidget, reason: 'der Tipp auf die Mitteilung öffnet die Preisalarme');
      await station('nach-tipp', seconds: 5);
    }
  });
}
