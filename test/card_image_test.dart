import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/cached_image.dart';

/// Ein Bild aus einem einzigen Bildpunkt.
final List<int> _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  late Directory dir;

  setUpAll(() => dir = Directory.systemTemp.createTempSync('bilder'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  testWidgets('Nach einem Wechsel der Adresse steht nicht mehr das Bild der vorigen Karte da', (tester) async {
    // Die Bilder liegen im Test in einem eigenen Ordner.
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => dir.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    // Das erste Bild liegt schon auf dem Gerät, das zweite lädt noch: Im Test
    // kommt sein Abruf nie zurück.
    const first = 'https://example.invalid/karten/eins.png';
    const second = 'https://example.invalid/karten/zwei.png';
    Directory('${dir.path}/kartenbilder').createSync();
    File('${dir.path}/kartenbilder/example.invalid_karten_eins.png').writeAsBytesSync(_png);
    final stored = await tester.runAsync(() => CardImageStore.instance.get(first));
    expect(stored, isNotNull);

    Widget row(String url) => MaterialApp(home: Center(child: CardImage(url: url)));
    await tester.pumpWidget(row(first));
    // Die Datei kommt außerhalb der gestellten Uhr des Tests an.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    // Dieselbe Adresse noch einmal: Das Bild bleibt ohne Flackern stehen.
    await tester.pumpWidget(row(first));
    expect(find.byType(Image), findsOneWidget);

    // Eine andere Karte rückt an die Stelle. Bis ihr Bild da ist, steht der
    // Platzhalter da und nicht das Bild der vorigen Karte.
    await tester.pumpWidget(row(second));
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.style_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
