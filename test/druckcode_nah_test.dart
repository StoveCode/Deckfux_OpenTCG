// Den Druckcode einer Karte mit offener Version nah fotografieren: Gelesen
// wird mit den Drucken der Karte als Vorgabe (Stove am 08.12.2026).
import 'dart:math' as math;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_screen.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import '../integration_test/support/quiet_camera.dart';

/// Eine Kamera, die beim ersten Versuch noch belegt ist, etwa weil der
/// Schwenk sie hält, und danach startet.
class _BusyOnce extends QuietCamera {
  int asked = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async {
    if (asked++ == 0) throw CameraException('CameraInUse', null);
    return super.availableCameras();
  }
}

/// Merkt sich, wie die Schärfe gestellt wurde.
class _FocusCamera extends QuietCamera {
  final List<String> focus = [];

  @override
  Future<void> setFocusPoint(int cameraId, math.Point<double>? point) async => focus.add('Punkt');

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async => focus.add(mode.name);
}

void main() {
  CardCandidate ruf(String code, {String set = 'Set'}) =>
      CardCandidate(game: Game.yugioh, name: 'Call of the Haunted', setName: set, setCode: code);

  final cands = [
    ruf('YS15-DED20'),
    ruf('STAX-DE014'),
    ruf('BP02-DE171'),
    ruf('BP03-DE187'),
    ruf('RA03-DE108'),
    ruf('RA05-DE076'),
    // Dieselbe Nummer in zwei Versionen bei Cardmarket.
    ruf('RA05-DE076'),
  ];

  test('sauber gelesen oder mit einem Lesefehler: der Druck', () {
    expect(PrintCodeScreen.match(cands, ['RA05-DE076']), 'RA05#076');
    expect(PrintCodeScreen.match(cands, ['1. Auflage', 'KA05-DE076']), 'RA05#076');
    expect(PrintCodeScreen.match(cands, ['BP02-DE17I']), 'BP02#171');
  });

  test('fremder Text oder ein Code, der zu zwei Drucken passt: nichts', () {
    expect(PrintCodeScreen.match(cands, ['Aktiviere diese Karte']), isNull);
    expect(PrintCodeScreen.match(cands, ['RA0']), isNull);
  });

  ScanResult result(List<CardCandidate> c, Confidence confidence, {Game game = Game.yugioh}) =>
      ScanResult(game: game, confidence: confidence, candidates: c, summary: '');

  test('der Knopf mit mehr als einem Druck oder ohne sichere Erkennung', () {
    expect(PrintCodeScreen.helps(result(cands, Confidence.auswahl)), isTrue);
    expect(PrintCodeScreen.helps(result([ruf('RA05-DE076'), ruf('RA05-DE076')], Confidence.auswahl)), isFalse);
    // Ein Vorschlag aus einem verlesenen Code, oder gar nichts erkannt
    // (Stoves Binderseite vom 08.12.2026): Das Nahfoto hilft.
    expect(PrintCodeScreen.helps(result([ruf('RA05-DE097')], Confidence.unsicher)), isTrue);
    expect(PrintCodeScreen.helps(result(const [], Confidence.nichtGefunden)), isTrue);
    expect(PrintCodeScreen.helps(result([ruf('RA05-DE097')], Confidence.sicher)), isFalse);
    final magic = [
      const CardCandidate(game: Game.magic, name: 'Karn', setName: 'A', setCode: 'DMU'),
      const CardCandidate(game: Game.magic, name: 'Karn', setName: 'B', setCode: 'BRO'),
    ];
    // Seit 1.18.0 auch bei Magic („Nummer nah fotografieren“).
    expect(PrintCodeScreen.helps(result(magic, Confidence.unsicher, game: Game.magic)), isTrue);
    expect(PrintCodeScreen.helps(result(magic.take(1).toList(), Confidence.sicher, game: Game.magic)), isFalse);
  });

  test('neu nachgeschlagen: zählt, wenn ein Treffer den gelesenen Code trägt', () {
    const read = YgoSetCode('RAOS', 'DE', '013');
    expect(PrintCodeScreen.confirms(result([ruf('RA05-DE013')], Confidence.unsicher), read), isTrue);
    expect(PrintCodeScreen.confirms(result([ruf('RA05-DE073')], Confidence.unsicher), read), isFalse);
    expect(PrintCodeScreen.confirms(result([ruf('RA05-DE073')], Confidence.sicher), null), isTrue);
    expect(PrintCodeScreen.confirms(result(const [], Confidence.nichtGefunden), read), isFalse);
  });

  testWidgets('Startet die Kamera nicht, geht es auf der Seite mit „Noch einmal versuchen“ weiter', (tester) async {
    final camera = _BusyOnce();
    CameraPlatform.instance = camera;
    await tester.pumpWidget(MaterialApp(
      home: PrintCodeScreen(candidates: cands, ocr: TextRecognitionService(), title: 'Call of the Haunted'),
    ));
    await tester.pump();
    expect(find.text('Die Kamera ließ sich nicht starten.'), findsOneWidget);
    expect(camera.fps, isEmpty);

    await tester.tap(find.text('Noch einmal versuchen'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(camera.fps.length, 1, reason: 'jetzt läuft die Kamera');
    expect(find.byKey(const ValueKey('druckcode-ausloeser')), findsOneWidget);
    // Wo der Code steht, ohne „rechts unter dem Bild“: Bei Pendelkarten
    // steht er unten links.
    expect(find.text('Den Druckcode in den Rahmen halten und auslösen. Bei Pendelkarten steht er unten links.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Unter Android löste ein Schärfepunkt eine einzelne Messung aus und hielt
  // die Schärfe dann fest (war der Autofokus im Scan aus: für die ganze
  // Seite). Dort stellt die Kamera darum wie im Scan durchgehend scharf; am
  // iPhone bleibt der Punkt in der Mitte.
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Schärfe beim Start (${platform.name})', (tester) async {
      final camera = _FocusCamera();
      CameraPlatform.instance = camera;
      await tester.pumpWidget(MaterialApp(
        home: PrintCodeScreen(candidates: cands, ocr: TextRecognitionService(), title: 'Call of the Haunted'),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('druckcode-ausloeser')), findsOneWidget);
      expect(camera.focus, platform == TargetPlatform.android ? ['auto'] : ['Punkt']);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(platform));
  }
}
