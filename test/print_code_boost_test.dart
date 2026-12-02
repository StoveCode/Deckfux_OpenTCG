// Aufbereitung des Druckcode-Ausschnitts bei Yu-Gi-Oh.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';

void main() {
  test('Schärfen zuerst, dann der Reihe nach, nur nach mehreren Fehlschlägen', () {
    final c = BoostChooser();
    expect(c.current, Boost.sharpen);
    for (var i = 0; i < BoostChooser.missLimit - 1; i++) {
      expect(c.report(codeRead: false), isNull);
    }
    expect(c.current, Boost.sharpen, reason: 'noch nicht genug Fehlschläge');
    c.report(codeRead: false);
    expect(c.current, Boost.codeStrip);
    // Der Streifen wirkt: Er bleibt und wird gemerkt.
    expect(c.report(codeRead: true), Boost.codeStrip);
    for (var i = 0; i < BoostChooser.missLimit - 1; i++) {
      c.report(codeRead: false);
    }
    expect(c.report(codeRead: true), Boost.codeStrip, reason: 'ein Treffer setzt die Zählung zurück');
    expect(c.current, Boost.codeStrip);
  });

  test('Gemerkte Aufbereitung gilt beim Start, eine unbekannte nicht', () {
    expect(BoostChooser(start: Boost.contrast).current, Boost.contrast);
    expect(BoostChooser(start: Boost.contrastSharpen).current, Boost.sharpen);
    expect(BoostChooser().current, Boost.sharpen);
    // Nach der letzten kommt wieder die erste.
    final c = BoostChooser(start: Boost.none);
    for (var i = 0; i < BoostChooser.missLimit; i++) {
      c.report(codeRead: false);
    }
    expect(c.current, Boost.sharpen);
  });

  test('Kontrast streckt flaue Bilder, Schärfen hebt Kanten', () {
    final flat = GrayImage(Uint8List.fromList([for (var i = 0; i < 100; i++) 100 + i % 20]), 10, 10);
    final s = PrintCodeBoost.stretch(flat);
    expect(s.bytes.reduce((a, b) => a < b ? a : b), lessThan(10));
    expect(s.bytes.reduce((a, b) => a > b ? a : b), greaterThan(245));
    // Eine Kante: links dunkel, rechts hell. Geschärft wird sie steiler.
    final edge = GrayImage(Uint8List.fromList([for (var i = 0; i < 400; i++) i % 20 < 10 ? 80 : 160]), 20, 20);
    final sh = PrintCodeBoost.sharpen(edge);
    expect(sh.bytes[20 * 10 + 9], lessThan(80));
    expect(sh.bytes[20 * 10 + 10], greaterThan(160));
  });
}
