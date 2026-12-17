// Einstellungen → Kartenbilder: Vorgabe „bei Bedarf“, ein Set über die Suche
// vorab laden, alles wieder löschen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/image_download.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/settings/images_screen.dart';

String mid(int n) => '${n.toRadixString(16).padLeft(8, '0')}-0000-0000-0000-000000000000';

void main() {
  late Directory tmp;
  late AppDb db;
  late List<String> asked;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('bilderseite');
    db = AppDb.at('${tmp.path}/t.sqlite');
    asked = [];
    void magic(int n, String set, String setName, String date) => db.db.execute(
        'INSERT INTO mtg_prints (id, name, name_norm, lang, set_code, set_name, collector_number, released_at, paper) '
        "VALUES (?, ?, ?, 'en', ?, ?, ?, ?, 1)",
        [mid(n), 'Karte $n', 'karte $n', set, setName, '$n', date]);
    magic(1, 'neo', 'Kamigawa: Neon Dynasty', '2022-02-18');
    magic(2, 'neo', 'Kamigawa: Neon Dynasty', '2022-02-18');
    magic(3, 'mh3', 'Modern Horizons 3', '2024-06-14');
    // Magic ist geladen, Yu-Gi-Oh nicht.
    db.setMeta('cards_magic_at', '2026-12-08');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  testWidgets('Vorgabe bei Bedarf; ein Set über die Suche laden; löschen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CardImageStore.forTest(
      Directory('${tmp.path}/kartenbilder'),
      MockClient((req) async {
        asked.add(req.url.toString());
        return http.Response.bytes(List.filled(1000, 7), 200);
      }),
      pause: HostPause(),
    );
    final images = CardImageDownload(db, store: store, pause: HostPause(), onWifi: () async => true);
    addTearDown(images.dispose);
    final cards = CardData(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));

    /// Lässt Dateizugriffe und Rechnen nebenher zu Ende laufen.
    Future<void> settle(bool Function() done, String what) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(done(), isTrue, reason: what);
    }

    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: CardImagesScreen(images: images, cards: cards)));
    await settle(() => find.text('noch keine').evaluate().isNotEmpty, 'Bestand gezählt');
    // Vorgabe: nichts vorab, nur im WLAN.
    expect(imagesSummary(images), 'bei Bedarf');
    expect(images.active, isFalse);
    expect(images.wifiOnly, isTrue);
    expect(find.text('Vorab laden'), findsNothing, reason: 'ohne Wahl kein Fortschritt');
    expect(find.text('3 Bilder, rund 41 KB'), findsOneWidget, reason: 'was „Alle“ bei Magic kostet');
    // Yu-Gi-Oh hat keine Kartendaten: Die Zeile sagt, warum es nichts vorab gibt.
    expect(find.text('Erst die Kartendaten laden'), findsOneWidget);
    expect(asked, isEmpty);

    // Einzelne Sets: Die Suche findet nach Name und nach Kürzel.
    await tester.tap(find.byKey(const ValueKey('bilder-sets-magic')));
    await tester.pump();
    await settle(() => find.text('Modern Horizons 3').evaluate().isNotEmpty, 'Sets gelistet');
    expect(find.text('Kamigawa: Neon Dynasty'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('set-suche')), 'neon');
    await tester.pump();
    expect(find.text('Modern Horizons 3'), findsNothing);
    expect(find.textContaining('NEO · 2022 · 2 Bilder'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('set-suche')), 'xyz');
    await tester.pump();
    expect(find.text('Kein Set passt zu „xyz“.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('set-suche')), 'NEO');
    await tester.pump();
    await tester.tap(find.text('Kamigawa: Neon Dynasty'));
    await tester.pump();
    expect(images.wants(const ImageScope(Game.magic, 'neo')), isTrue);
    await settle(() => images.complete && asked.length == 2, 'beide Bilder des Sets geladen');
    expect(asked.toSet(), {magicImageUrl(mid(1)), magicImageUrl(mid(2))}, reason: 'nur das gewählte Set');
    await settle(() => find.textContaining('2 Bilder auf dem Gerät').evaluate().isNotEmpty, 'Stand des Sets');
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await settle(() => find.textContaining('2 Bilder · ').evaluate().isNotEmpty, 'Bestand nach dem Laden');
    expect(find.text('2 von 3 auf dem Gerät'), findsOneWidget);
    expect(find.text('Vorab laden'), findsOneWidget);
    expect(imagesSummary(images), 'geladen');

    // Nur im WLAN lässt sich abschalten.
    // Bis ans Ende scrollen: Unten am Rand läge der Schalter unter der Meldung.
    await tester.scrollUntilVisible(find.byKey(const ValueKey('bilder-loeschen')), 200);
    await tester.pumpAndSettle();
    expect(find.text('Gilt nur fürs Laden vorab'), findsOneWidget, reason: 'Untertitel statt Fußtext');
    await tester.tap(find.byKey(const ValueKey('bilder-wlan')));
    await tester.pump();
    expect(images.wifiOnly, isFalse);

    // Löschen nimmt Bilder und Wahl zurück.
    await tester.scrollUntilVisible(find.byKey(const ValueKey('bilder-loeschen')), 200);
    await tester.tap(find.byKey(const ValueKey('bilder-loeschen')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Gespeicherte Bilder löschen?'), findsOneWidget);
    // Rot und mit der Schriftfarbe für Rot: Ohne sie blieb die Schrift im
    // Dunkeln dunkelgrün.
    final delete = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '2 löschen'));
    final colors = Theme.of(tester.element(find.text('2 löschen'))).colorScheme;
    expect((delete.style?.backgroundColor?.resolve({}), delete.style?.foregroundColor?.resolve({})),
        (colors.error, colors.onError));
    await tester.tap(find.text('2 löschen'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(() => find.text('2 Bilder gelöscht.').evaluate().isNotEmpty, 'gelöscht');
    expect(images.active, isFalse);
    expect(imagesSummary(images), 'bei Bedarf');
    await settle(() => find.text('noch keine').evaluate().isNotEmpty, 'Bestand nach dem Löschen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Nach dem Neustart ist alles Gewählte da: voller Balken statt eines leeren', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Ein Set war gewählt; nach dem Neustart sind „done“ und „total“ 0.
    db.setMeta(CardImageDownload.wantedKey, '["magic|neo"]');
    final store = CardImageStore.forTest(
      Directory('${tmp.path}/kartenbilder'),
      MockClient((_) async => http.Response('', 500)),
      pause: HostPause(),
    );
    final images = CardImageDownload(db, store: store, pause: HostPause(), onWifi: () async => true);
    addTearDown(images.dispose);
    final cards = CardData(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: CardImagesScreen(images: images, cards: cards)));
    await tester.pump();
    expect(images.active, isTrue);
    expect((images.phase, images.total, images.failed), (ImagePhase.idle, 0, 0));
    expect(find.text('Alles Gewählte liegt auf dem Gerät. Kommen neue Karten dazu, lädt die App ihre Bilder nach.'),
        findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1.0, reason: 'ein leerer Balken widerspräche dem Satz darunter');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
  });

  testWidgets('Ohne Kartendaten führt „Alle Bilder vorab laden“ zu den Kartendaten statt gesperrt zu sein',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = CardImageStore.forTest(
      Directory('${tmp.path}/kartenbilder'),
      MockClient((req) async {
        asked.add(req.url.toString());
        return http.Response.bytes(List.filled(1000, 7), 200);
      }),
      pause: HostPause(),
    );
    final images = CardImageDownload(db, store: store, pause: HostPause(), onWifi: () async => true);
    addTearDown(images.dispose);
    final cards = CardData(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    var opened = 0;

    /// Lässt Dateizugriffe und Rechnen nebenher zu Ende laufen.
    Future<void> settle(bool Function() done, String what) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(done(), isTrue, reason: what);
    }

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: CardImagesScreen(images: images, cards: cards, onOpenCardData: () => opened++),
    ));
    await settle(() => find.text('noch keine').evaluate().isNotEmpty, 'Bestand gezählt');
    // Yu-Gi-Oh ist nicht geladen: kein gesperrter Schalter, sondern der Weg dorthin.
    final row = find.widgetWithText(GroupRow, 'Erst die Kartendaten laden');
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(Switch)), findsNothing);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump();
    expect(opened, 1);
    expect(images.wantsAll(Game.yugioh), isFalse, reason: 'die Zeile lädt selbst nichts');
    expect(asked, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ein einzelnes Bild heißt „1 Bild“: im Set, im Bestand und in der Rückfrage', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Jedes Set mit einem Bild: Von NEO bleibt nur Karte 2.
    db.db.execute('DELETE FROM mtg_prints WHERE id = ?', [mid(1)]);
    final store = CardImageStore.forTest(
      Directory('${tmp.path}/kartenbilder'),
      MockClient((req) async {
        asked.add(req.url.toString());
        return http.Response.bytes(List.filled(1000, 7), 200);
      }),
      pause: HostPause(),
    );
    final images = CardImageDownload(db, store: store, pause: HostPause(), onWifi: () async => true);
    addTearDown(images.dispose);
    final cards = CardData(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));

    /// Lässt Dateizugriffe und Rechnen nebenher zu Ende laufen.
    Future<void> settle(bool Function() done, String what) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(done(), isTrue, reason: what);
    }

    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: CardImagesScreen(images: images, cards: cards)));
    await settle(() => find.text('noch keine').evaluate().isNotEmpty, 'Bestand gezählt');
    await tester.tap(find.byKey(const ValueKey('bilder-sets-magic')));
    await tester.pump();
    await settle(() => find.text('Modern Horizons 3').evaluate().isNotEmpty, 'Sets gelistet');
    expect(find.textContaining('NEO · 2022 · 1 Bild, rund'), findsOneWidget);
    await tester.tap(find.text('Modern Horizons 3'));
    await tester.pump();
    await settle(() => images.complete && asked.length == 1, 'das Bild des Sets geladen');
    await settle(() => find.textContaining('MH3 · 2024 · 1 Bild auf dem Gerät').evaluate().isNotEmpty, 'Stand des Sets');
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await settle(() => find.textContaining('1 Bild · ').evaluate().isNotEmpty, 'Bestand nach dem Laden');
    await settle(() => find.text('1 von 2 auf dem Gerät').evaluate().isNotEmpty, 'Stand bei Magic');
    await tester.ensureVisible(find.byKey(const ValueKey('bilder-alle-magic')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bilder-alle-magic')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Es fehlt noch 1 Bild, rund'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(images.wantsAll(Game.magic), isFalse);
    expect(tester.takeException(), isNull);
  });
}
