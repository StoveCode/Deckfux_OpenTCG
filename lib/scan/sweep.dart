import 'dart:ui';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/models.dart';
import '../data/ygo_resolver.dart';
import 'art_match.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'multi_scan.dart';
import 'scan_aggregator.dart';
import 'signal_parser.dart';
import 'text_recognition_service.dart';

/// Schwenk über die Seite nach dem Foto „Mehrere Karten“ (seit 1.17.0, für
/// Magic seit 1.18.0: dort belegen Set-Kürzel und Sammlernummer unten links
/// den Druck).
///
/// Stove am 08.12.2026: nur ein Vorgang, der Rest automatisch, aber nichts
/// raten. Auf dem Foto der ganzen Seite ist der Druckcode oft zu klein. Nach
/// dem Foto bleibt die Kamera an; fährt das Handy nah über die Karten, liest
/// jedes Bild des Schwenks die Karten darin wie ein kleines Foto. Eine Karte,
/// deren Druck dabei belegt ist (Druckcode und Titel oder Kartencode), ist
/// eine Sichtung. Sie gilt für eine offene Karte des Fotos nur, wenn klar
/// ist, welche Karte der Seite gemeint ist: Liegt dieselbe Karte mehrfach auf
/// der Seite, weiß die App nicht, welche davon im Bild war. Dann rückt der
/// gelesene Druck in der Auswahl nur nach vorn.

/// Ein im Schwenk belegter Druck einer Karte.
class SweepSighting {
  const SweepSighting({required this.result, required this.printKey, this.title, this.passcode});

  /// Das Ergebnis des Nachschlagens: sicher, oder eine Auswahl von Versionen
  /// genau eines Drucks.
  final ScanResult result;

  /// Set-Kürzel und Nummer des Drucks ('RA05#097', bei Magic 'MKM#123').
  final String printKey;

  /// Gelesener Titel und Kartencode, falls vorhanden.
  final String? title;
  final String? passcode;

  CardCandidate get card => result.best ?? result.candidates.first;

  /// Schlüssel eines Drucks ohne Sprachteil: Yu-Gi-Oh Set-Kürzel und
  /// Nummer aus dem Druckcode, Magic Set und Sammlernummer.
  static String? keyOf(CardCandidate c) {
    if (c.game == Game.magic) {
      final set = c.setCode ?? '', number = c.collectorNumber ?? '';
      return set.isEmpty || number.isEmpty ? null : '${set.toUpperCase()}#$number';
    }
    final p = ygoCodeParts(c.setCode ?? '');
    return p == null ? null : '${p.$1}#${p.$3}';
  }

  /// Eine Sichtung aus einem Ergebnis, oder null, wenn der Druck nicht
  /// belegt ist: nur sicher, oder eine Auswahl, deren Versionen alle zu
  /// einem Druck gehören. Nie aus einem gedeuteten Code (unsicher).
  static SweepSighting? from(ScanResult r, ScanSnapshot s) {
    if (r.candidates.isEmpty) return null;
    if (r.confidence != Confidence.sicher && r.confidence != Confidence.auswahl) return null;
    final keys = {for (final c in r.candidates) keyOf(c)};
    if (keys.length != 1 || keys.first == null) return null;
    if (r.confidence == Confidence.sicher && r.best == null) return null;
    return SweepSighting(result: r, printKey: keys.first!, title: s.bestName, passcode: s.passcode?.value);
  }
}

/// Eine Karte auf dem Foto der Seite, wie der Schwenk sie sieht.
class SweepSlot {
  SweepSlot({required this.names, this.title, this.passcode, required this.open});

  /// Normierte Namen (englisch und gedruckt) aller Treffer der Karte.
  final Set<String> names;

  /// Gelesener Titel und Kartencode auf dem Foto.
  final String? title;
  final String? passcode;

  /// Noch offen: weder übernommen noch sicher erkannt.
  final bool open;

  factory SweepSlot.of(ScanResult? result, ScanSnapshot s, {required bool open}) => SweepSlot(
        names: {
          for (final c in result?.candidates ?? const <CardCandidate>[]) ...[
            normName(c.name),
            if (c.printedName != null) normName(c.printedName!),
          ],
        },
        title: s.bestName,
        passcode: s.passcode?.value,
        open: open,
      );

  /// Kann die Sichtung diese Karte sein? Derselbe Name, derselbe Kartencode
  /// oder ein sehr ähnlicher gelesener Titel (der Vorschlag des Fotos kann
  /// aus einem verlesenen Code kommen).
  bool fits(SweepSighting s) {
    final c = s.card;
    if (names.contains(normName(c.name))) return true;
    if (c.printedName != null && names.contains(normName(c.printedName!))) return true;
    if (passcode != null && passcode == s.passcode) return true;
    final t = title;
    if (t == null || normName(t).length < 5) return false;
    return nameSimilarity(t, c.name) >= 0.8 || (c.printedName != null && nameSimilarity(t, c.printedName!) >= 0.8);
  }
}

/// Was der Schwenk für eine offene Karte ergibt.
class SweepVerdict {
  const SweepVerdict._(this.result, {required this.decided});

  /// Der Druck ist belegt und die Karte der Seite eindeutig: [result] gilt
  /// (sicher, oder die Versionen genau dieses Drucks zur Wahl).
  const SweepVerdict.decided(ScanResult result) : this._(result, decided: true);

  /// Gelesen, aber nicht eindeutig zuzuordnen: Die gelesenen Drucke stehen
  /// in [result] vorn, gewählt wird von Hand.
  const SweepVerdict.sorted(ScanResult result) : this._(result, decided: false);

  final ScanResult result;
  final bool decided;
}

/// Sammelt die Sichtungen eines Schwenks und entscheidet je offener Karte.
class SweepBook {
  final List<SweepSighting> _seen = [];

  List<SweepSighting> get sightings => List.unmodifiable(_seen);

  void add(SweepSighting s) => _seen.add(s);

  /// Das Urteil für die Karte [index] unter [slots], oder null, wenn der
  /// Schwenk zu ihr nichts beiträgt. [current] ist ihr bisheriges Ergebnis.
  SweepVerdict? verdict(List<SweepSlot> slots, int index, ScanResult? current) {
    final slot = slots[index];
    if (!slot.open) return null;
    final mine = [for (final s in _seen) if (slot.fits(s)) s];
    if (mine.isEmpty) return null;
    final cards = {for (final s in mine) normName(s.card.name)};
    final keys = <String, int>{};
    for (final s in mine) {
      keys[s.printKey] = (keys[s.printKey] ?? 0) + 1;
    }
    // Eindeutig nur, wenn alle Sichtungen eine Karte und einen Druck zeigen
    // und keine andere Karte der Seite (auch keine schon erkannte) dieselbe
    // sein könnte.
    final others = [
      for (final (i, o) in slots.indexed)
        if (i != index && mine.any(o.fits)) i,
    ];
    if (cards.length == 1 && keys.length == 1 && others.isEmpty) {
      return SweepVerdict.decided(mine.first.result);
    }
    // Sonst: die gelesenen Drucke vorn, die meistgesehenen zuerst, dahinter
    // die bisherigen Treffer.
    final order = keys.keys.toList()..sort((a, b) => keys[b]!.compareTo(keys[a]!));
    final front = <CardCandidate>[];
    final seenIds = <String>{};
    String id(CardCandidate c) => '${c.cardmarketId}|${c.setCode}|${c.variant}';
    for (final k in order) {
      for (final s in mine.where((s) => s.printKey == k)) {
        for (final c in s.result.candidates) {
          if (seenIds.add(id(c))) front.add(c);
        }
      }
    }
    final rest = [for (final c in current?.candidates ?? const <CardCandidate>[]) if (seenIds.add(id(c))) c];
    final game = current?.game ?? mine.first.result.game;
    final read = order.map((k) => k.replaceFirst('#', game == Game.magic ? ' ' : '-')).join(', ');
    return SweepVerdict.sorted(ScanResult(
      game: game,
      confidence: Confidence.auswahl,
      candidates: [...front, ...rest],
      summary: others.isNotEmpty
          ? tr('Beim Schwenk gelesen: $read. Diese Karte liegt mehrfach auf der Seite, bitte wählen.',
              'Read while panning: $read. This card is on the page more than once, please choose.')
          : tr('Beim Schwenk gelesen: $read. Die Bilder zeigten verschiedene Drucke, bitte wählen.',
              'Read while panning: $read. The images showed different prints, please choose.'),
      steps: current?.steps ?? const [],
    ));
  }
}

/// Liest ein Bild des Schwenks: jede Karte darin wie auf einem kleinen Foto,
/// dann nachgeschlagen. Gibt die Sichtungen zurück.
class SweepReader {
  SweepReader(this.ocr, this.lookup, {this.wanted});

  final TextRecognitionService ocr;
  final CardLookup lookup;

  /// Kann ein gelesener Titel zu einer offenen Karte gehören? Ohne Angabe
  /// wird jeder nachgeschlagen.
  final bool Function(String? title)? wanted;

  /// [game]: das Spiel der offenen Karten, null bei beiden.
  Future<List<SweepSighting>> read(FrameLuma luma, {Game? game}) async {
    // Ohne Umrisse: Im nahen Bild ist der Text groß genug, und es geht
    // schneller.
    final photo = await MultiScan(ocr, outlines: false).read(luma, forced: game);
    return _sightings([for (final c in photo.cards) c.snapshot]);
  }

  /// Ein Bild aus dem Kamerastrom. Ist darin keine Karte ganz zu sehen
  /// (nah über einer Karte füllt sie das Bild), zählt das ganze Bild als
  /// eine Karte. Liest es dabei Teile zweier Karten, passen Druckcode und
  /// Titel nicht zusammen: Das Nachschlagen fragt dann nach, und eine
  /// Rückfrage ist keine Sichtung.
  Future<List<SweepSighting>> readFrame(CameraFrame frame, {Game? game}) async {
    final photo = await MultiScan(ocr, outlines: false).read(frame.luma, forced: game);
    final out = await _sightings([for (final c in photo.cards) c.snapshot]);
    if (out.isNotEmpty || photo.cards.length > 1) return out;
    final whole = await ocr.read(frame);
    final reading = SignalParser.parse(
      FrameMapper.linesInFrame(whole, Offset.zero & whole.imageSize, margin: 0),
      forced: game,
    );
    return _sightings([(ScanAggregator(minVotes: 1)..add(reading)).snapshot(forced: game)]);
  }

  Future<List<SweepSighting>> _sightings(List<ScanSnapshot> snapshots) async {
    final out = <SweepSighting>[];
    for (final s in snapshots) {
      // Nur Bilder, die den Druck zeigen: bei Yu-Gi-Oh der Druckcode, bei
      // Magic die Sammlernummer.
      final code = s.ygoSetCode != null || s.ygoSetCodesSeen.isNotEmpty || s.ygoCodeLines.isNotEmpty;
      if (!code && s.collector == null) continue;
      if (s.names.isEmpty && s.passcode == null) continue;
      // Magic: Ein Titel, der zu keiner offenen Karte passt (im nahen Bild
      // oft eine Zeile Kartentext), würde über das Netz gesucht, Bild für
      // Bild. Er kann keiner offenen Karte helfen.
      final want = wanted;
      if (s.game == Game.magic && want != null && !want(s.bestName)) continue;
      try {
        final sighting = SweepSighting.from(await lookup.resolve(s), s);
        if (sighting != null) out.add(sighting);
      } catch (_) {
        // Diese Karte zählt nicht, die übrigen schon.
      }
    }
    return out;
  }
}
