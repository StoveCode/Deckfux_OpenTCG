// Automatischer Zoom: Größe der Karte aus ihrem Text, und was daraus folgt.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/auto_zoom.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';

/// Zeilen einer Karte, deren Mitte bei [centerY] liegt und die [scale] mal so
/// groß ist wie der Rahmen.
List<RawLine> card(Rect frame, double scale, {double centerY = 0.5, bool foot = true, bool title = true}) {
  final h = frame.height * scale, w = frame.width * scale;
  final top = frame.top + frame.height * centerY - h / 2;
  final left = frame.center.dx - w / 2;
  RawLine at(String text, double y) =>
      RawLine(text, Rect.fromLTWH(left + w * 0.08, top + h * y - 8, w * 0.6, 16));
  return [
    if (title) at('Mauer der Omen', 0.07),
    at('Kreatur — Mauer', 0.58),
    at('Verteidiger', 0.66),
    at('Wenn die Mauer der Omen ins Spiel kommt, ziehe eine Karte.', 0.72),
    if (foot) at('™ & © 1993-2010 Wizards of the Coast LLC 53/248', 0.95),
  ];
}

void main() {
  const frame = Rect.fromLTWH(90, 330, 900, 1257);

  test('Füllt die Karte den Rahmen, misst der Text rund 1', () {
    final fill = AutoZoom.measure(card(frame, 1), frame)!;
    expect(fill.fill, closeTo(1, 0.01));
    expect(fill.anchored, isTrue);
  });

  test('Kleine und zu große Karten werden als solche gemessen', () {
    expect(AutoZoom.measure(card(frame, 0.7), frame)!.fill, closeTo(0.7, 0.01));
    expect(AutoZoom.measure(card(frame, 1.25), frame)!.fill, closeTo(1.25, 0.01));
  });

  test('Ohne Fußzeile ist die Messung nur eine Untergrenze', () {
    final fill = AutoZoom.measure(card(frame, 1, foot: false), frame)!;
    expect(fill.anchored, isFalse);
    expect(fill.fill, lessThan(0.9), reason: 'der Text endet weit über dem Kartenrand');
  });

  test('Keine Messung bei zu wenig Text oder wenn die Karte nicht mittig liegt', () {
    expect(AutoZoom.measure(const [], frame), isNull);
    expect(AutoZoom.measure(card(frame, 1).take(2), frame), isNull);
    expect(AutoZoom.measure(card(frame, 0.7, centerY: 0.2), frame), isNull);
    // Text weit neben dem Rahmen zählt nicht.
    final beside = [for (final l in card(frame, 1)) RawLine(l.text, l.box.shift(const Offset(1200, 0)))];
    expect(AutoZoom.measure(beside, frame), isNull);
  });

  test('Der Zoom bleibt, solange die Karte den Rahmen ungefähr füllt', () {
    for (final f in [0.88, 0.95, 1.0, 1.08]) {
      expect(AutoZoom.next(2.5, CardFill(f, anchored: true), min: 2.2, max: 3.5), isNull, reason: '$f');
    }
  });

  test('Kleine Karte: näher heran, aber nur mit sicherer Messung', () {
    expect(AutoZoom.next(2.5, const CardFill(0.75, anchored: true), min: 2.2, max: 3.5), closeTo(3.2, 0.01));
    expect(AutoZoom.next(2.5, const CardFill(0.75, anchored: false), min: 2.2, max: 3.5), isNull);
    // Nie über die Obergrenze, und je Schritt höchstens um die Hälfte.
    expect(AutoZoom.next(3.2, const CardFill(0.5, anchored: true), min: 2.2, max: 3.5), 3.5);
    expect(AutoZoom.next(1.0, const CardFill(0.3, anchored: true), min: 1.0, max: 4.0), 1.5);
  });

  test('Zu große Karte: weiter weg, auch ohne Fußzeile, aber nie unter die Untergrenze', () {
    expect(AutoZoom.next(3.0, const CardFill(1.3, anchored: false), min: 2.2, max: 3.5), closeTo(2.2, 0.01));
    expect(AutoZoom.next(2.2, const CardFill(1.4, anchored: true), min: 2.2, max: 3.5), isNull,
        reason: 'am Anschlag: Dann hilft nur mehr Abstand');
  });

  test('Nach dem Nachstellen passt die Karte: Der Zoom pendelt sich ein', () {
    var zoom = 2.5;
    var size = 0.7; // Größe der Karte im Rahmen beim jetzigen Zoom
    for (var i = 0; i < 4; i++) {
      final next = AutoZoom.next(zoom, CardFill(size, anchored: true), min: 2.2, max: 3.5);
      if (next == null) break;
      size *= next / zoom;
      zoom = next;
    }
    expect(size, inInclusiveRange(0.86, 1.10));
    expect(AutoZoom.next(zoom, CardFill(size, anchored: true), min: 2.2, max: 3.5), isNull);
  });
}
