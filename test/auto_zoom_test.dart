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

  // Stoves Einzelscan vom 08.12.2026: Karte in einer Hülle auf einer
  // Binderseite. Über dem Rahmen stand die Fußzeile der Karte darüber, und
  // die App meldete „zu nah“, obwohl die Karte den Rahmen nicht füllte.
  test('Text der Nachbarkarten im Binder zählt nicht mit', () {
    final h = frame.height * 0.87, w = frame.width * 0.87;
    final top = frame.center.dy - h / 2, left = frame.center.dx - w / 2;
    RawLine at(String text, double y) => RawLine(text, Rect.fromLTWH(left + w * 0.08, y - 8, w * 0.6, 16));
    List<RawLine> eldlich({bool title = true}) => [
          if (title) at('Eldlich der goldene Lord', top + h * 0.07),
          at('[Zombie/Effekt]', top + h * 0.75),
          at('Du kannst diese Karte vom Friedhof auf die Hand nehmen.', top + h * 0.80),
          at('ATK/2500 DEF/2800', top + h * 0.89),
          at('95440946 1. Auflage', top + h * 0.95),
        ];
    final neighbors = [
      at('ATK/ 400 DEF/ 300', frame.top - frame.height * 0.06),
      at('Psi-Reflektor', frame.bottom + frame.height * 0.08),
    ];
    final fill = AutoZoom.measure([...neighbors, ...eldlich()], frame)!;
    expect(fill.fill, closeTo(0.87, 0.01));
    expect(fill.anchored, isTrue);
    // Der Titel geht in der Spiegelung der Hülle unter: keine Meldung „zu nah“.
    final glare = AutoZoom.measure([...neighbors, ...eldlich(title: false)], frame);
    expect(glare == null || glare.fill < 1.10, isTrue, reason: '$glare');
  });

  test('Keine Messung bei zu wenig Text oder wenn die Karte nicht mittig liegt', () {
    expect(AutoZoom.measure(const [], frame), isNull);
    expect(AutoZoom.measure(card(frame, 1).take(2), frame), isNull);
    expect(AutoZoom.measure(card(frame, 0.7, centerY: 0.2), frame), isNull);
    // Text weit neben dem Rahmen zählt nicht.
    final beside = [for (final l in card(frame, 1)) RawLine(l.text, l.box.shift(const Offset(1200, 0)))];
    expect(AutoZoom.measure(beside, frame), isNull);
  });

  test('Lage der Karte aus dem Text, auch wenn sie nicht im Rahmen liegt', () {
    // Die Karte ist 85 % so groß wie der Rahmen und liegt etwas tiefer.
    final lines = card(frame, 0.85, centerY: 0.55);
    final r = AutoZoom.locate(lines, frame)!;
    final h = frame.height * 0.85, w = frame.width * 0.85;
    expect(r.height, closeTo(h, h * 0.02));
    expect(r.top, closeTo(frame.top + frame.height * 0.55 - h / 2, h * 0.02));
    expect(r.left, closeTo(frame.center.dx - w / 2, w * 0.02));
    // Ohne Fußzeile gibt es keine verlässliche Lage.
    expect(AutoZoom.locate(card(frame, 1, foot: false), frame), isNull);
  });

  test('Lage: Eine einzelne Zeile weiter rechts oder links verschiebt den Rand nicht', () {
    final base = card(frame, 1);
    // Yu-Gi-Oh druckt das Attribut oben rechts über dem Namen.
    final attribute = RawLine('FINSTERNIS', Rect.fromLTWH(frame.left + frame.width * 0.78, frame.top + frame.height * 0.045, 120, 14));
    // Eine einzelne Kennung ganz links unten.
    final code = RawLine('25784595', Rect.fromLTWH(frame.left + frame.width * 0.03, frame.top + frame.height * 0.93, 90, 12));
    final r = AutoZoom.locate([attribute, ...base, code], frame)!;
    expect(r.left, closeTo(frame.left, frame.width * 0.02));
    expect(r.width, closeTo(frame.width, frame.width * 0.06));
  });

  test('Lage: Unglaubwürdig große Karten zählen nicht', () {
    // Text einer Nachbarkarte weit unterhalb täuscht eine riesige Karte vor.
    final lines = [
      ...card(frame, 0.8, centerY: 0.45, foot: false),
      RawLine('™ & © 1993-2010 Wizards of the Coast LLC 53/248',
          Rect.fromLTWH(frame.left + 80, frame.bottom + frame.height * 0.14, 500, 14)),
    ];
    final r = AutoZoom.locate(lines, frame);
    expect(r == null || r.height <= frame.height * 1.35, isTrue);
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

  group('Zoom für die Kamera des Geräts (iPhone)', () {
    test('iPhone 14 Pro: dieselben Werte wie bisher fest eingestellt', () {
      // 24 mm Kleinbild sind 73,7 Grad über die lange Seite, scharf ab 20 cm.
      final p = ZoomPlan.fromFacts({'bildwinkel': 73.7, 'nahMillimeter': 200});
      expect(p.base, ZoomPlan.iphone.base);
      expect(p.min, ZoomPlan.iphone.min);
      expect(p.max, ZoomPlan.iphone.max);
      expect(p.fillDistance, closeTo(93, 1));
      expect(p.nearLimit, 200);
    });

    test('Engerer Bildwinkel und kürzere Naheinstellgrenze: weniger Zoom für denselben Abstand', () {
      // 26 mm Kleinbild sind 69,4 Grad, scharf ab 15 cm.
      final p = ZoomPlan.fromFacts({'bildwinkel': 69.4, 'nahMillimeter': 150});
      expect(p.fillDistance, closeTo(101, 1));
      expect(p.min, closeTo(1.9, 0.01));
      expect(p.base, closeTo(2.3, 0.01));
      expect(p.max, closeTo(3.3, 0.01));
    });

    test('Ohne brauchbaren Bildwinkel gelten die festen Werte', () {
      for (final facts in [
        <Object?, Object?>{'bildwinkel': null},
        {'bildwinkel': 0.0, 'nahMillimeter': 200},
        {'bildwinkel': 170.0},
      ]) {
        final p = ZoomPlan.fromFacts(facts);
        expect((p.base, p.min, p.max), (2.5, 2.2, 3.5), reason: '$facts');
        expect(p.fillDistance, isNull);
      }
    });
  });

  group('Zoom für die Kamera des Geräts (Android)', () {
    test('Übliche Hauptkamera: Die Karte füllt den Rahmen aus 20 bis 33 cm', () {
      // Hauptkamera eines Pixel 9 (Werte aus dem Datenblatt des Sensors):
      // 6,9 mm Brennweite, Sensor 9,8 x 7,35 mm.
      final p = ZoomPlan.fromCamera(focalLength: 6.9, sensorWidth: 9.8, sensorHeight: 7.35, nearDiopters: 10);
      expect(p.fillDistance, closeTo(98.6, 0.5));
      expect(p.base, 2.4);
      expect(p.min, 2.0);
      expect(p.max, 3.3);
      // Abstand bei gefülltem Rahmen: Zoom mal Abstand bei 1,0-fach.
      expect(p.min * p.fillDistance!, inInclusiveRange(185, 205));
      expect(p.max * p.fillDistance!, inInclusiveRange(320, 340));
    });

    test('Ohne Angaben des Geräts gelten die Werte einer üblichen Hauptkamera', () {
      final p = ZoomPlan.fromCamera();
      expect((p.base, p.min, p.max), (2.5, 2.1, 3.5));
      expect(p.fillDistance, isNull);
      // Unsinnige Angaben zählen nicht.
      final odd = ZoomPlan.fromCamera(focalLength: 0.2, sensorWidth: 9, sensorHeight: 7, nearDiopters: 0);
      expect((odd.base, odd.min, odd.max), (2.5, 2.1, 3.5));
      expect(odd.nearLimit, isNull);
      expect(ZoomPlan.fromFacts(null).base, 2.5);
    });

    test('Stellt die Kamera erst ab 25 cm scharf, liegt der Zoom höher', () {
      final p = ZoomPlan.fromCamera(focalLength: 6.9, sensorWidth: 9.8, sensorHeight: 7.35, nearDiopters: 4);
      expect(p.nearLimit, 250);
      // Mit Reserve: Die Karte füllt den Rahmen frühestens aus 29 cm.
      expect(p.min * p.fillDistance!, greaterThanOrEqualTo(250 * 1.1));
      expect(p.base, greaterThan(p.min));
      expect(p.max, greaterThan(p.base));
    });

    test('Kamera aus mehreren Linsen: Es zählt die Hauptlinse, nicht die Makro-Linse', () {
      final p = ZoomPlan.fromFacts({
        'brennweite': 6.9,
        'sensorBreite': 9.8,
        'sensorHoehe': 7.35,
        // Für die ganze Kamera nennt das Gerät die Grenze des Ultraweitwinkels.
        'nahDioptrien': 33.0,
        'teile': [
          {'brennweite': 2.0, 'sensorBreite': 5.6, 'sensorHoehe': 4.2, 'nahDioptrien': 33.0},
          {'brennweite': 6.9, 'sensorBreite': 9.8, 'sensorHoehe': 7.35, 'nahDioptrien': 4.0},
        ],
      });
      expect(p.nearLimit, 250);
      expect(p.fillDistance, closeTo(98.6, 0.5));
    });

    test('Kleiner Sensor im Format 16:9 und fehlende Einzelwerte', () {
      // Schon 16:9: Die kurze Seite gilt ganz.
      final wide = ZoomPlan.fromCamera(focalLength: 4.0, sensorWidth: 5.76, sensorHeight: 3.24);
      expect(wide.fillDistance, closeTo(63 / 0.8 * 4.0 / 3.24, 0.5));
      final part = ZoomPlan.fromFacts({'brennweite': 5.0, 'nahDioptrien': 8.0});
      expect(part.fillDistance, isNull);
      expect(part.nearLimit, 125);
      expect(part.min, 2.1);
    });
  });
}
