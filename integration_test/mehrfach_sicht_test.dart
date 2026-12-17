// Sichttest für das Foto mit mehreren Karten: Die Seite liest statt der
// Kamera eine Bilddatei, zusammengesetzt aus den Testfotos (Simulatoren
// haben keine Kamera). Geprüft wird, dass sicher erkannte Karten abgehakt
// sind, eine offene Karte erst nach der Auswahl, dass sich ein Haken wieder
// wegnehmen lässt und dass erst „Fertig“ die abgehakten Karten in die
// Bibliothek bringt (seit 1.13.1). An jeder Station wartet der Test für ein
// Bildschirmfoto von außen.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter test integration_test/mehrfach_sicht_test.dart -d <gerät>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=FOTO=gemischt3x3] [--dart-define=SPRACHE=en]
//       [--dart-define=NUR=deck|zeigen]
//
// NUR prüft „Nur scannen“ (seit 1.28.0): `deck` mit einem Magic-Deck als
// Ziel (die Karten kommen nur ins Deck, Yu-Gi-Oh-Karten nirgends hin),
// `zeigen` ohne Deck (nichts wird abgelegt; eine Karte wird im Blatt doch
// für die Bibliothek vorgemerkt).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/print_code_screen.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import 'support/collage.dart';
import 'support/kamerabild.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const dbUrl = String.fromEnvironment('DB_URL');
const foto = String.fromEnvironment('FOTO', defaultValue: 'gemischt3x3');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const bildUrl = String.fromEnvironment('BILD_URL');
const nur = String.fromEnvironment('NUR');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Foto mit mehreren Karten: Liste, Auswahl, Herausnehmen', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, session);
    db.setMeta(AppSettings.scanOnlyKey, nur.isEmpty ? null : '1');
    final deck = nur == 'deck' ? trade.createDeck(Game.magic, 'Nur-scannen-Test', const []) : null;
    final ziel = deck == null ? ScanTarget.parse(null) : ScanTarget.deck(deck.id);

    final file = File(p.join((await getTemporaryDirectory()).path, 'mehrfach.png'));
    if (bildUrl.isNotEmpty) {
      // Ein fertiges Foto, etwa eine Binderseite.
      final r = await http.get(Uri.parse(bildUrl));
      expect(r.statusCode, 200, reason: 'Foto nicht erreichbar');
      await file.writeAsBytes(r.bodyBytes, flush: true);
    } else {
      // Das Foto: zusammensetzen und als Datei ablegen, wie die Kamera es täte.
      final photos = <String, ui.Image>{};
      for (final c in cases) {
        final r = await http.get(Uri.parse('$base/${c.$1}.jpg'));
        expect(r.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
        final codec = await ui.instantiateImageCodec(r.bodyBytes);
        photos[c.$1] = (await codec.getNextFrame()).image;
      }
      final (_, w, h, placed) = collages.firstWhere((c) => c.$1 == foto);
      final collage = await composeCollage(photos, placed, w, h);
      final buffer = await ui.ImmutableBuffer.fromUint8List(collage.rgba);
      final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
      final image = (await (await descriptor.instantiateCodec()).getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    }

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    final before = session.count;
    // Die Seite wird wie aus dem Scan heraus geöffnet: „Fertig“ schließt sie
    // und gibt die übernommenen Karten zurück.
    Object? popped;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('oeffnen'),
              onPressed: () async {
                popped = await Navigator.of(context).push<Object?>(MaterialPageRoute(
                  builder: (_) => MultiScanScreen(
                    lookup: lookup,
                    session: session,
                    ocr: TextRecognitionService(),
                    goal: ziel,
                    trade: trade,
                    photo: file.path,
                  ),
                ));
              },
              child: const Text('Mehrere Karten'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('oeffnen')));
    final stand = find.byKey(const ValueKey('stand'));
    String text() => stand.evaluate().isEmpty ? '…' : tester.widget<Text>(stand).data ?? '…';
    for (var i = 0; i < 600 && text().contains('…'); i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // Die Liste baut nur die sichtbaren Zeilen: Gezählt wird an der Kopfzeile.
    int checks() {
      final numbers = RegExp(r'\d+').allMatches(text()).map((m) => int.parse(m[0]!)).toList();
      return numbers.isEmpty ? 0 : numbers.first;
    }

    final first = checks();
    final open = find.byIcon(Icons.chevron_right).evaluate().length;
    // ignore: avoid_print
    print('SICHT stand="${text()}" bibliothek=+${session.count - before}');
    expect(session.count, before, reason: 'Vor „Fertig“ kommt nichts in die Bibliothek');
    expect(first, greaterThan(0));
    await station('liste');

    // Eine offene Karte: Die Auswahl fragt nach der Version, danach ist sie
    // abgehakt.
    var picked = first;
    if (open > 0) {
      await tap(find.byIcon(Icons.chevron_right));
      expect(find.byType(ResultSheet), findsOneWidget);
      // Bei Yu-Gi-Oh mit mehreren Drucken: Druckcode nah fotografieren. Im
      // Simulator gibt es keine Kamera; geprüft wird der Weg hin und zurück.
      final nah = find.byKey(const ValueKey('druckcode-nah'));
      // ignore: avoid_print
      print('SICHT druckcode-nah=${nah.evaluate().length}');
      if (nah.evaluate().isNotEmpty) {
        await tap(nah);
        await station('druckcode', seconds: 3);
        expect(find.byType(PrintCodeScreen), findsOneWidget);
        await tester.pageBack();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.byType(PrintCodeScreen), findsNothing);
        await tap(find.byIcon(Icons.chevron_right));
        expect(find.byType(ResultSheet), findsOneWidget);
      }
      await station('auswahl');
      await tap(find.byType(CandidateTile));
      await tap(find.text(nur == 'zeigen' ? tr('Zeigen', 'Show') : tr('Übernehmen', 'Add')));
      picked++;
      expect(checks(), picked);
      expect(session.count, before);
    }

    if (nur == 'zeigen') {
      // Nichts wird abgelegt: Die Zeilen tragen das Auge und den Preis,
      // Antippen zeigt die Karte. Von dort wird eine doch vorgemerkt.
      expect(find.byIcon(Icons.check_circle), findsNothing);
      await tap(find.byIcon(scanOnlyIcon));
      expect(find.text(tr('Gescannte Karte', 'Scanned card')), findsOneWidget);
      await station('blatt', seconds: 8);
      await tap(find.byKey(const ValueKey('gescannt-hinzufuegen')));
      expect(find.textContaining(tr('· wird hinzugefügt', '· will be added')), findsOneWidget);
      expect(find.textContaining(tr('1 Karte wird hinzugefügt', '1 card will be added')), findsOneWidget);
      await station('vorgemerkt');
      await tap(find.byKey(const ValueKey('fertig')));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(MultiScanScreen), findsNothing);
      expect(session.count - before, 1, reason: 'nur die vorgemerkte Karte kommt in die Bibliothek');
      expect((popped as List?)?.length, 1);
      await station('ende', seconds: 3);
      return;
    }
    if (deck != null) {
      // Die Magic-Karten kommen nur ins Deck, die Yu-Gi-Oh-Karten nirgends hin.
      await station('deck-liste');
      await tap(find.byKey(const ValueKey('fertig')));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(MultiScanScreen), findsNothing);
      expect(session.count, before, reason: 'mit „Nur scannen“ bleibt die Bibliothek, wie sie war');
      final imDeck = trade.lines(deck).fold<int>(0, (n, l) => n + l.quantity);
      // ignore: avoid_print
      print('SICHT deck=$imDeck abgehakt=$picked');
      expect(imDeck, greaterThan(0));
      expect(imDeck, lessThanOrEqualTo(picked));
      expect((popped as List?)?.length, imDeck);
      await station('ende', seconds: 3);
      return;
    }

    // Einen Haken wieder wegnehmen.
    await tap(find.byIcon(Icons.check_circle));
    await station('karte');
    await tap(find.text(tr('Nicht übernehmen', 'Do not add')));
    picked--;
    expect(checks(), picked);

    // Fertig: Erst jetzt kommen die abgehakten Karten in die Bibliothek.
    await tap(find.byKey(const ValueKey('fertig')));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(MultiScanScreen), findsNothing);
    expect((popped as List?)?.length, picked);
    expect(session.count - before, picked);
    await station('ende', seconds: 3);
  }, timeout: const Timeout(Duration(minutes: 15)));
}
