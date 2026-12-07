import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/card_finder.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';

/// Eine Textzeile einer Karte, die in [card] liegt: [cx] und [cy] sind die
/// Mitte der Zeile, [w] und [h] ihre Größe, alles in Anteilen der Karte.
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

double iou(Rect a, Rect b) {
  final i = a.intersect(b);
  if (i.width <= 0 || i.height <= 0) return 0;
  final s = i.width * i.height;
  return s / (a.width * a.height + b.width * b.height - s);
}

void main() {
  const frame = Rect.fromLTWH(104, 351, 872, 1218);

  group('Kartenfinder', () {
    test('Eine Karte im Rahmen: Lage stimmt', () {
      final found = CardFinder.find(magic(frame, 'Goldnacht-Erlöserin'));
      expect(found, hasLength(1));
      expect(found.single.anchored, isTrue);
      expect(iou(found.single.rect, frame), greaterThan(0.9));
    });

    test('Die Karte liegt kleiner und verschoben: Der Finder folgt ihr', () {
      final card = Rect.fromLTWH(frame.left + 120, frame.top + 260, frame.width * 0.7, frame.height * 0.7);
      final found = CardFinder.at(monster(card, 'KNOCHEN-ERZUNTERWELTLER'), frame);
      expect(found, isNotNull);
      expect(iou(found!.rect, card), greaterThan(0.9));
    });

    test('Mehrere Karten: jede einzeln, in Lesereihenfolge', () {
      const w = 600.0, h = 838.0;
      final cards = [
        const Rect.fromLTWH(100, 100, w, h),
        const Rect.fromLTWH(800, 110, w, h),
        const Rect.fromLTWH(100, 1050, w, h),
        const Rect.fromLTWH(800, 1060, w, h),
      ];
      final lines = [
        ...magic(cards[0], 'Mauer der Omen'),
        ...monster(cards[1], 'FUNNY DARK RABBIT'),
        ...monster(cards[2], 'ROTER NOVA-DRACHE'),
        ...magic(cards[3], 'Makindi-Greif'),
      ];
      final found = CardFinder.find(lines);
      expect(found, hasLength(4));
      for (final (i, c) in cards.indexed) {
        expect(iou(found[i].rect, c), greaterThan(0.85), reason: 'Karte ${i + 1}');
      }
    });

    test('Zauberkarten ohne lesbare Fußzeile: Titel und Klammerzeile reichen', () {
      // Die Zeilen aus Stoves Foto vom 07.12.2026 (zwei Zauberkarten, aus
      // der Nähe und unscharf): Außer Titel und Klammerzeile war fast nichts
      // zu lesen, auch die Klammerzeile nur verstümmelt.
      const lines = [
        RawLine('ANGELECHY PROBLEM', Rect.fromLTWH(88, 1023, 978, 164)),
        RawLine('ISPELLCARD', Rect.fromLTWH(642, 1171, 493, 102)),
        RawLine('KEN OUNCLER HRSONER NEN', Rect.fromLTWH(1526, 1079, 1011, 159)),
        RawLine('ZAUERKIRIE', Rect.fromLTWH(2049, 1271, 652, 99)),
        RawLine('1ievl', Rect.fromLTWH(93, 2522, 103, 56)),
      ];
      final found = CardFinder.find(lines);
      expect(found, hasLength(2));
      // Gemessen am Bildschirmfoto: links rund 1300 x 2000, rechts rund
      // 1450 x 2140 Bildpunkte.
      expect(found[0].rect.center.dx, lessThan(1000));
      expect(found[1].rect.center.dx, greaterThan(1700));
      expect(found[1].rect.height, closeTo(2140, 250));
      expect(found[0].rect.height, closeTo(2000, 350));
    });

    test('Eine Zeile wie „Zauberkarte“ ohne Titel darüber ist keine Karte', () {
      const lines = [
        RawLine('ZAUBERKARTE', Rect.fromLTWH(600, 400, 500, 90)),
        RawLine('Irgendein Text', Rect.fromLTWH(100, 1500, 700, 80)),
      ];
      expect(CardFinder.find(lines), isEmpty);
    });

    test('Text ohne Karte: nichts gefunden', () {
      final lines = [
        const RawLine('Einkaufszettel', Rect.fromLTWH(100, 100, 400, 40)),
        const RawLine('Milch, Brot, Butter', Rect.fromLTWH(100, 160, 500, 40)),
        const RawLine('Käse und Eier', Rect.fromLTWH(100, 220, 420, 40)),
      ];
      expect(CardFinder.find(lines), isEmpty);
    });
  });

  group('Kartenspur', () {
    test('Ohne Fund gilt der Rahmen, mit Fund die Lage der Karte, aber nur kurz', () {
      final track = CardTrack();
      final t0 = DateTime(2026, 12, 7, 12);
      expect(track.expected(frame, now: t0), frame);
      final card = Rect.fromLTWH(frame.left + 60, frame.top + 90, frame.width * 0.85, frame.height * 0.85);
      final seen = track.update(magic(card, 'Kabira-Scheideweg'), frame, now: t0);
      expect(iou(seen, card), greaterThan(0.9));
      expect(iou(track.expected(frame, now: t0.add(const Duration(milliseconds: 300))), card), greaterThan(0.9));
      // Nach einer Sekunde ohne Fund liegt dort vielleicht keine Karte mehr.
      expect(track.expected(frame, now: t0.add(const Duration(milliseconds: 1000))), frame);
    });

    test('Ein Bild ohne Karte ändert nichts, Zurücksetzen vergisst die Lage', () {
      final track = CardTrack();
      final t0 = DateTime(2026, 12, 7, 12);
      final card = Rect.fromLTWH(frame.left + 60, frame.top + 90, frame.width * 0.85, frame.height * 0.85);
      track.update(monster(card, 'DINGIRSU'), frame, now: t0);
      final next = track.update(const [], frame, now: t0.add(const Duration(milliseconds: 100)));
      expect(iou(next, card), greaterThan(0.9));
      track.reset();
      expect(track.expected(frame, now: t0.add(const Duration(milliseconds: 200))), frame);
    });
  });
}
