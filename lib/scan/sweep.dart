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
import 'print_code_boost.dart';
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
  const SweepSighting({
    required this.result,
    required this.printKey,
    this.title,
    this.passcode,
    this.at,
    this.around = const [],
  });

  /// Wo die Karte im Bild des Schwenks lag, null, wenn das ganze Bild als
  /// eine Karte gelesen wurde.
  final Rect? at;

  /// Die übrigen Karten im selben Bild, mit gelesenem Titel: Über sie findet
  /// die App, welches Exemplar einer mehrfach liegenden Karte im Bild war.
  final List<SweepNeighbour> around;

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
  static SweepSighting? from(ScanResult r, ScanSnapshot s, {Rect? at, List<SweepNeighbour> around = const []}) {
    if (r.candidates.isEmpty) return null;
    if (r.confidence != Confidence.sicher && r.confidence != Confidence.auswahl) return null;
    final keys = {for (final c in r.candidates) keyOf(c)};
    if (keys.length != 1 || keys.first == null) return null;
    if (r.confidence == Confidence.sicher && r.best == null) return null;
    return SweepSighting(
      result: r,
      printKey: keys.first!,
      title: s.bestName,
      passcode: s.passcode?.value,
      at: at,
      around: around,
    );
  }
}

/// Eine andere Karte im selben Bild des Schwenks: wo sie lag und welcher
/// Titel darauf gelesen wurde.
class SweepNeighbour {
  const SweepNeighbour(this.rect, this.title);

  final Rect rect;
  final String? title;
}

/// Eine Karte auf dem Foto der Seite, wie der Schwenk sie sieht.
class SweepSlot {
  SweepSlot({required this.names, this.title, this.passcode, required this.open, this.printKey, this.rect});

  /// Normierte Namen (englisch und gedruckt) aller Treffer der Karte.
  final Set<String> names;

  /// Gelesener Titel und Kartencode auf dem Foto.
  final String? title;
  final String? passcode;

  /// Noch offen: weder übernommen noch sicher erkannt.
  final bool open;

  /// Bei einer entschiedenen Karte ihr Druck ([SweepSighting.keyOf]), null,
  /// wenn er nicht feststeht.
  final String? printKey;

  /// Wo die Karte auf dem Foto der Seite liegt.
  final Rect? rect;

  /// [picked]: die abgehakte Version, falls es eine gibt.
  factory SweepSlot.of(ScanResult? result, ScanSnapshot s, {required bool open, CardCandidate? picked, Rect? rect}) {
    final cands = result?.candidates ?? const <CardCandidate>[];
    final keys = {for (final c in cands) SweepSighting.keyOf(c)};
    return SweepSlot(
      names: {
        for (final c in cands) ...[
          normName(c.name),
          if (c.printedName != null) normName(c.printedName!),
        ],
      },
      title: s.bestName,
      passcode: s.passcode?.value,
      open: open,
      printKey: picked != null ? SweepSighting.keyOf(picked) : (keys.length == 1 ? keys.first : null),
      rect: rect,
    );
  }

  /// Passt der gelesene Titel einer Karte im Bild zu dieser Karte der Seite?
  bool titled(String title) {
    final t = normName(title);
    if (t.length < 5) return false;
    if (names.contains(t)) return true;
    for (final n in names) {
      if (nameSimilarity(title, n) >= 0.8 || titlePart(title, n)) return true;
    }
    final own = this.title;
    return own != null && (nameSimilarity(title, own) >= 0.8 || titlePart(title, own) || titlePart(own, title));
  }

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
    return nameSimilarity(t, c.name) >= 0.8 ||
        (c.printedName != null && nameSimilarity(t, c.printedName!) >= 0.8) ||
        titlePart(t, c.name) ||
        (c.printedName != null && titlePart(t, c.printedName!));
  }
}

/// Ist der gelesene Titel [read] der Anfang oder das Ende von [name], und
/// zwar mindestens acht Zeichen und die Hälfte des Namens? So kommt ein
/// Titel an, dessen Anfang unter der Hülle liegt („KORD COOLIA“ für
/// DoSolfakkord Coolia, Stoves Binderseite vom 08.12.2026) oder dessen Ende
/// abgeschnitten ist.
bool titlePart(String read, String name) {
  final r = normName(read).replaceAll(' ', ''), n = normName(name).replaceAll(' ', '');
  if (r.length < 8 || r.length * 2 < n.length || r.length >= n.length) return false;
  return n.startsWith(r) || n.endsWith(r);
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

  /// Zu jeder Sichtung das Bild, aus dem sie stammt.
  final List<int> _frameOf = [];
  int _frames = 0;

  List<SweepSighting> get sightings => List.unmodifiable(_seen);

  /// Eine Sichtung aus einem eigenen Bild.
  void add(SweepSighting s) => addFrame([s]);

  /// Die Sichtungen eines Bildes. Zwei davon sind zwei verschiedene Karten.
  void addFrame(List<SweepSighting> seen) {
    if (seen.isEmpty) return;
    _frames++;
    for (final s in seen) {
      _seen.add(s);
      _frameOf.add(_frames);
    }
  }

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
    if (cards.length == 1 && others.isNotEmpty) {
      final group = _group(slots, index, mine);
      if (group != null) {
        final located = _located(slots, group, mine);
        final here = located[index];
        if (here != null) {
          // Über die Nachbarn im Bild belegt, und alle Sichtungen hier zeigen
          // denselben Druck.
          if ({for (final s in here) s.printKey}.length == 1) return SweepVerdict.decided(here.first.result);
        } else if (_copyFor(slots, index, mine, group, located) case final s?) {
          return SweepVerdict.decided(s.result);
        }
      }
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

  /// Dieselbe Karte liegt mehrfach auf der Seite (seit 1.20.0, Stoves
  /// Binderseite vom 08.12.2026 mit zwei Platinfarbenen Apparaten). Welches
  /// Exemplar im Bild war, weiß die App nicht, wohl aber, wie viele
  /// Exemplare welchen Druck sicher tragen: Zwei verschiedene Drucke sind
  /// zwei Exemplare, zwei Sichtungen in einem Bild auch. Ein Druck, der
  /// einmal gesehen wurde, belegt also ein Exemplar, nicht beide. Exemplare,
  /// deren Druck schon feststeht, brauchen ihren Druck selbst. Was bleibt,
  /// geht der Reihe nach an die offenen Exemplare: Für die Sammlung ist es
  /// gleich, welche Stelle der Seite welchen Druck bekommt.
  ///
  /// Nur, wenn alle Karten, zu denen die Sichtungen passen, dieselben
  /// Treffer haben (dieselbe Karte sind) und jede Sichtung über den Namen
  /// passt.
  SweepSighting? _copyFor(
      List<SweepSlot> slots, int index, List<SweepSighting> mine, List<int> group, Map<int, List<SweepSighting>> located) {
    // Je Druck die meisten Sichtungen in einem Bild.
    final perFrame = <(int, String), int>{};
    for (final (n, s) in _seen.indexed) {
      if (!mine.contains(s)) continue;
      final k = (_frameOf[n], s.printKey);
      perFrame[k] = (perFrame[k] ?? 0) + 1;
    }
    final copies = <String, int>{};
    for (final MapEntry(:key, :value) in perFrame.entries) {
      if (value > (copies[key.$2] ?? 0)) copies[key.$2] = value;
    }
    for (final i in group) {
      // Schon entschieden, oder über die Nachbarn belegt.
      final here = located[i];
      final k = !slots[i].open
          ? slots[i].printKey
          : here == null
              ? null
              : {for (final s in here) s.printKey}.length == 1
                  ? here.first.printKey
                  : '';
      if (!slots[i].open && k == null) return null;
      if (k == null) continue;
      if ((copies[k] ?? 0) > 0) copies[k] = copies[k]! - 1;
    }
    final open = [for (final i in group) if (slots[i].open && located[i] == null) i];
    final order = copies.keys.toList()..sort();
    final proven = [for (final k in order) for (var n = 0; n < copies[k]!; n++) k];
    final at = open.indexOf(index);
    if (at < 0 || at >= proven.length) return null;
    return mine.firstWhere((s) => s.printKey == proven[at]);
  }

  /// Die Karten der Seite, die dieselbe Karte sind wie [index] und zu
  /// denen die Sichtungen passen, oder null, wenn eine Sichtung auch zu einer
  /// anderen Karte passen könnte oder nicht über den Namen passt.
  static List<int>? _group(List<SweepSlot> slots, int index, List<SweepSighting> mine) {
    final slot = slots[index];
    if (slot.names.isEmpty) return null;
    bool named(SweepSighting s) =>
        slot.names.contains(normName(s.card.name)) ||
        (s.card.printedName != null && slot.names.contains(normName(s.card.printedName!)));
    if (!mine.every(named)) return null;
    final group = <int>[];
    for (final (i, o) in slots.indexed) {
      if (i != index && !mine.any(o.fits)) continue;
      if (o.names.length != slot.names.length || !o.names.containsAll(slot.names)) return null;
      group.add(i);
    }
    return group;
  }

  /// Welches Exemplar war im Bild (seit 1.20.0)? Liegt im selben Bild eine
  /// andere Karte, deren Titel genau zu einer Karte der Seite außerhalb der
  /// Gruppe passt, ist ihr Abstand zur Sichtung, in Kartenbreiten gemessen,
  /// derselbe wie auf dem Foto der Seite. Passt dazu genau ein Exemplar
  /// (höchstens 0,45 Kartenbreiten daneben, jedes andere mindestens 0,75),
  /// gehört die Sichtung zu ihm. Widersprechen sich zwei Nachbarn, zählt die
  /// Sichtung für keines.
  static Map<int, List<SweepSighting>> _located(List<SweepSlot> slots, List<int> group, List<SweepSighting> mine) {
    final out = <int, List<SweepSighting>>{};
    final pageRects = [for (final s in slots) ?s.rect];
    if (pageRects.length < 2 || group.any((g) => slots[g].rect == null)) return out;
    final widths = [for (final r in pageRects) r.width]..sort();
    final unitPage = widths[widths.length ~/ 2];
    if (unitPage <= 0) return out;
    for (final s in mine) {
      final at = s.at;
      if (at == null || s.around.isEmpty) continue;
      // Ganz zu sehende Karten haben die volle Breite, angeschnittene weniger.
      final unitFrame = [at.width, for (final n in s.around) n.rect.width].reduce((a, b) => a > b ? a : b);
      if (unitFrame <= 0) continue;
      int? found;
      var clash = false;
      for (final n in s.around) {
        final title = n.title;
        if (title == null) continue;
        final anchors = [for (final (i, o) in slots.indexed) if (o.rect != null && o.titled(title)) i];
        if (anchors.length != 1 || group.contains(anchors.first)) continue;
        final a = slots[anchors.first].rect!;
        final d = (at.center - n.rect.center) / unitFrame;
        var best = double.infinity, second = double.infinity;
        int? pick;
        for (final g in group) {
          final e = (slots[g].rect!.center - a.center) / unitPage;
          final dist = (d - e).distance;
          if (dist < best) {
            second = best;
            best = dist;
            pick = g;
          } else if (dist < second) {
            second = dist;
          }
        }
        if (pick == null || best > 0.45 || second < 0.75) continue;
        if (found != null && found != pick) clash = true;
        found = pick;
      }
      if (found != null && !clash) (out[found] ??= []).add(s);
    }
    return out;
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

  /// Wo im zuletzt gelesenen Bild die Schrift der Karte liegt, die der
  /// Mitte am nächsten ist: bei Yu-Gi-Oh der Druckcode rechts unter dem
  /// Bild, bei Magic die Nummer unten links. Anteile des aufrechten Bildes,
  /// null ohne Karte. Der Schwenk stellt dorthin scharf (seit 1.20.0).
  Offset? focus;

  /// Im zuletzt gelesenen Bild lag mindestens eine Karte.
  bool sawCard = false;

  /// [game]: das Spiel der offenen Karten, null bei beiden.
  Future<List<SweepSighting>> read(FrameLuma luma, {Game? game}) async {
    // Ohne Umrisse: Im nahen Bild ist der Text groß genug, und es geht
    // schneller.
    final photo = await MultiScan(ocr, outlines: false).read(luma, forced: game);
    _note(photo, luma, game);
    return _sightings(photo.cards);
  }

  /// Ein Bild aus dem Kamerastrom. Ist darin keine Karte ganz zu sehen
  /// (nah über einer Karte füllt sie das Bild), zählt das ganze Bild als
  /// eine Karte. Liest es dabei Teile zweier Karten, passen Druckcode und
  /// Titel nicht zusammen: Das Nachschlagen fragt dann nach, und eine
  /// Rückfrage ist keine Sichtung.
  Future<List<SweepSighting>> readFrame(CameraFrame frame, {Game? game}) async {
    final photo = await MultiScan(ocr, outlines: false).read(frame.luma, forced: game);
    _note(photo, frame.luma, game);
    final out = await _sightings(photo.cards);
    if (out.isNotEmpty || photo.cards.length > 1) return out;
    final whole = await ocr.read(frame);
    final reading = SignalParser.parse(
      FrameMapper.linesInFrame(whole, Offset.zero & whole.imageSize, margin: 0),
      forced: game,
    );
    return _read([(ScanAggregator(minVotes: 1)..add(reading)).snapshot(forced: game)]);
  }

  void _note(MultiPhoto photo, FrameLuma luma, Game? forced) {
    final w = luma.uprightWidth.toDouble(), h = luma.uprightHeight.toDouble();
    sawCard = photo.cards.isNotEmpty;
    focus = null;
    if (w <= 0 || h <= 0) return;
    final center = Offset(w / 2, h / 2);
    var best = double.infinity;
    for (final c in photo.cards) {
      final d = (c.rect.center - center).distanceSquared;
      if (d >= best) continue;
      best = d;
      final (fx, fy) = switch (c.snapshot.game ?? forced) {
        // Pendelmonster tragen den Druckcode unten links, in der Zeile von
        // ATK und DEF (Stove am 08.12.2026).
        Game.yugioh when isPendulum(c.lines.map((l) => l.text)) => (0.22, 0.91),
        Game.yugioh => (0.74, 0.735),
        Game.magic => (0.2, 0.93),
        null => (0.5, 0.5),
      };
      final r = c.rect;
      focus = Offset(((r.left + r.width * fx) / w).clamp(0.0, 1.0), ((r.top + r.height * fy) / h).clamp(0.0, 1.0));
    }
  }

  /// Die Karten eines Bildes, jede mit ihrer Lage und den übrigen Karten
  /// des Bildes als Nachbarn.
  Future<List<SweepSighting>> _sightings(List<PhotoCard> cards) => _read(
        [for (final c in cards) c.snapshot],
        at: [for (final c in cards) c.rect],
        titles: [for (final c in cards) c.snapshot.bestName],
      );

  Future<List<SweepSighting>> _read(List<ScanSnapshot> snapshots, {List<Rect>? at, List<String?>? titles}) async {
    final out = <SweepSighting>[];
    for (final (n, s) in snapshots.indexed) {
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
        final around = at == null
            ? const <SweepNeighbour>[]
            : [
                for (final (i, r) in at.indexed)
                  if (i != n) SweepNeighbour(r, titles?[i]),
              ];
        final sighting = SweepSighting.from(await lookup.resolve(s), s, at: at?[n], around: around);
        if (sighting != null) out.add(sighting);
      } catch (_) {
        // Diese Karte zählt nicht, die übrigen schon.
      }
    }
    return out;
  }
}
