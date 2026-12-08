import 'dart:convert';
import 'dart:typed_data';

import '../core/language.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Bereich eines Decks. Magic kennt Hauptdeck und Sideboard, Yu-Gi-Oh Main,
/// Extra und Side Deck. Der Name des Werts ist zugleich der gespeicherte
/// Schlüssel.
enum DeckZone {
  main,
  extra,
  side;

  /// Bezeichnung, wie die Spieler sie kennen. Bei Yu-Gi-Oh heißen die
  /// Bereiche in beiden Sprachen gleich.
  String label(Game game) => switch (this) {
        DeckZone.main => game == Game.yugioh ? 'Main Deck' : tr('Hauptdeck', 'Main deck'),
        DeckZone.extra => 'Extra Deck',
        DeckZone.side => game == Game.yugioh ? 'Side Deck' : 'Sideboard',
      };

  /// Überschrift in kopierten Listen. Sie bleibt englisch, so lesen sie auch
  /// andere Programme.
  String header(Game game) => switch (this) {
        DeckZone.main => game == Game.yugioh ? 'Main Deck' : 'Deck',
        DeckZone.extra => 'Extra Deck',
        DeckZone.side => game == Game.yugioh ? 'Side Deck' : 'Sideboard',
      };

  static DeckZone parse(Object? stored) => switch (stored) {
        'side' => DeckZone.side,
        'extra' => DeckZone.extra,
        _ => DeckZone.main,
      };

  /// Die Bereiche, die ein Spiel kennt, in der Reihenfolge der Anzeige.
  static List<DeckZone> of(Game game) =>
      game == Game.yugioh ? const [DeckZone.main, DeckZone.extra, DeckZone.side] : const [DeckZone.main, DeckZone.side];
}

/// Eine Zeile einer eingefügten Deckliste.
typedef ListCard = ({int quantity, String name, DeckZone zone});

/// Liest Decklisten, wie Arena, Moxfield, Archidekt, MTGO, YGOPRODeck und
/// andere sie ausgeben, samt ihrer Bereiche.
class DeckList {
  const DeckList._();

  static final RegExp _main = RegExp(
    r'^(commanders?|befehlshaber|deck|main|main ?deck|mainboard|hauptdeck)$', // l10n-ok
    caseSensitive: false,
  );
  static final RegExp _ygoMain = RegExp(r'^(monsters?|spells?|traps?|zauber|fallen)$', caseSensitive: false); // l10n-ok
  static final RegExp _side = RegExp(r'^(sideboard|side ?board|side|side ?deck)$', caseSensitive: false);
  static final RegExp _extra = RegExp(r'^(extra|extra ?deck|fusion ?deck)$', caseSensitive: false);

  /// Was unter diesen Überschriften steht, gehört nicht ins Deck. Der
  /// Gefährte (Companion) steht bei Arena zusätzlich im Sideboard.
  static final RegExp _outside = RegExp(
    r'^(maybeboard|considering|companion|tokens?|planes?|schemes?|attractions?|stickers?)$',
    caseSensitive: false,
  );

  static final RegExp _card = RegExp(r'^(?:(\d{1,3})\s*[xX]?\s+)?(.+?)(?:\s*\([^()]*\))?$');

  static final RegExp _leaders = RegExp(r'^(commanders?|befehlshaber)$', caseSensitive: false); // l10n-ok

  /// Der Bereich, den eine Überschrift einleitet. `skip` heißt: Die Karten
  /// darunter gehören nicht ins Deck. `leaders` heißt: Darunter stehen die
  /// Commander. Ohne Bereich und ohne `skip` ist die Zeile keine Überschrift.
  static ({DeckZone? zone, bool skip, bool leaders}) _section(String line, Game game) {
    var text = line.trim();
    // „// Sideboard“, „#extra“ und „!side“ (YDK), „SIDEBOARD:“, „Sideboard (15)“.
    text = text.replaceFirst(RegExp(r'^(//|#|!)\s*'), '');
    text = text.replaceFirst(RegExp(r'\s*(\(\d+\))?\s*:?$'), '');
    if (_side.hasMatch(text)) return (zone: DeckZone.side, skip: false, leaders: false);
    if (_extra.hasMatch(text)) return (zone: DeckZone.extra, skip: false, leaders: false);
    if (_main.hasMatch(text)) return (zone: DeckZone.main, skip: false, leaders: _leaders.hasMatch(text));
    if (game == Game.yugioh && _ygoMain.hasMatch(text)) return (zone: DeckZone.main, skip: false, leaders: false);
    if (_outside.hasMatch(text)) return (zone: null, skip: true, leaders: false);
    return (zone: null, skip: false, leaders: false);
  }

  /// Zerlegt eine Textliste in Karten mit Bereich. Zeilen wie „4 Name“,
  /// „4x Name“ oder „Name“; Set und Nummer am Ende werden abgetrennt.
  /// Überschriften wie „Sideboard“ oder „Extra Deck“ legen den Bereich der
  /// folgenden Karten fest, „SB: 2 Name“ den einer Zeile. Ohne jede
  /// Überschrift gilt bei Magic die Regel von MTGO: Nach einer Leerzeile
  /// folgt das Sideboard, wenn davor ein ganzes Deck steht und danach
  /// höchstens 15 Karten. Bei Yu-Gi-Oh zählt auch ein Link „ydke://…“.
  static List<ListCard> parse(String text, Game game) => [
        for (final r in _read(text, game)) (quantity: r.quantity, name: r.name, zone: r.zone),
      ];

  /// Die Commander einer Liste: unter der Überschrift „Commander“, mit
  /// „*CMDR*“ oder „[Commander…]“ markiert, wie bei MTGO ein oder zwei
  /// einzelne Karten nach der letzten Leerzeile, oder wie in den Exporten von
  /// MTGTop8 ein oder zwei einzelne Karten als Sideboard, wenn das Deck damit
  /// 100 Karten hat. [parse] stellt sie ins Hauptdeck.
  static List<String> commanders(String text, Game game) => [
        for (final r in _read(text, game))
          if (r.leader) r.name,
      ];

  static List<_Row> _read(String text, Game game) {
    if (game == Game.yugioh) {
      final ydke = _ydke(text);
      if (ydke != null) return ydke;
    }
    final out = <_Row>[];
    var zone = DeckZone.main;
    var outside = false;
    var leaders = false;
    var marked = false;
    var block = 0;
    var blank = false;
    for (final raw in const LineSplitter().convert(text)) {
      var line = ScanSession.cleanListLine(raw);
      if (line.isEmpty) {
        blank = true;
        // Die Commander-Überschrift gilt bis zur nächsten Leerzeile.
        leaders = false;
        continue;
      }
      final section = _section(line, game);
      if (section.zone != null || section.skip) {
        zone = section.zone ?? zone;
        outside = section.skip;
        leaders = section.leaders;
        marked = true;
        continue;
      }
      if (line.startsWith('//') || line.startsWith('#') || line.startsWith('!')) continue;
      var lineZone = zone;
      final sb = RegExp(r'^SB:\s*', caseSensitive: false).firstMatch(line);
      if (sb != null) {
        line = line.substring(sb.end);
        lineZone = DeckZone.side;
        marked = true;
      }
      if (outside && sb == null) continue;
      final m = _card.firstMatch(line);
      final name = m?.group(2)?.trim() ?? '';
      if (name.isEmpty) continue;
      if (blank && out.isNotEmpty) block++;
      blank = false;
      final tagged = raw.contains('*CMDR*') || RegExp(r'\[[^\]]*commander', caseSensitive: false).hasMatch(raw);
      out.add((
        quantity: int.tryParse(m!.group(1) ?? '') ?? 1,
        name: name,
        zone: lineZone,
        block: block,
        leader: game == Game.magic && lineZone == DeckZone.main && (leaders || tagged),
      ));
    }
    if (game != Game.magic || out.any((r) => r.leader)) return out;
    int count(bool Function(_Row) test) => out.where(test).fold(0, (a, r) => a + r.quantity);
    final total = count((_) => true);
    // MTGTop8 führt die Commander eines Decks mit 100 Karten im Sideboard
    // (MTGO-Text und Magic-Workstation-Datei); ein Sideboard hat ein solches Deck sonst nicht.
    final side = out.where((r) => r.zone == DeckZone.side).toList();
    if (total == 100 && side.isNotEmpty && side.length <= 2 && side.every((r) => r.quantity == 1)) {
      return [
        for (final r in out)
          r.zone == DeckZone.side ? (quantity: 1, name: r.name, zone: DeckZone.main, block: r.block, leader: true) : r,
      ];
    }
    if (!marked && block == 1) {
      final deck = count((r) => r.block == 0);
      final rest = total - deck;
      // Ein oder zwei einzelne Karten am Ende eines Decks mit 100 Karten
      // sind die Commander, kein Sideboard.
      if (total == 100 && rest <= 2) {
        return [
          for (final r in out)
            r.block == 1 && r.quantity == 1 && rest == out.where((o) => o.block == 1).length
                ? (quantity: 1, name: r.name, zone: r.zone, block: 1, leader: true)
                : r,
        ];
      }
      if (deck >= 40 && rest <= 15) {
        return [
          for (final r in out) r.block == 1 ? (quantity: r.quantity, name: r.name, zone: DeckZone.side, block: 1, leader: false) : r,
        ];
      }
    }
    return out;
  }

  /// Ein Link „ydke://Main!Extra!Side!“, wie YGOPRODeck, EDOPro und
  /// DuelingBook ihn ausgeben: je Bereich die Passcodes als Base64, je Karte
  /// vier Byte in der Reihenfolge Little Endian. Null, wenn der Text keinen
  /// solchen Link enthält. Die Passcodes stehen als Name in der Liste, die
  /// Datenbank macht daraus den Kartennamen.
  static List<_Row>? _ydke(String text) {
    final at = text.indexOf('ydke://');
    if (at < 0) return null;
    final parts = text.substring(at + 7).split(RegExp(r'\s')).first.split('!');
    final out = <_Row>[];
    for (final (i, zone) in const [DeckZone.main, DeckZone.extra, DeckZone.side].indexed) {
      if (i >= parts.length) break;
      final List<int> bytes;
      try {
        final code = parts[i];
        bytes = base64.decode(code.padRight((code.length + 3) ~/ 4 * 4, '='));
      } on FormatException {
        return const [];
      }
      if (bytes.length % 4 != 0) return const [];
      final data = ByteData.sublistView(Uint8List.fromList(bytes));
      final counts = <int, int>{};
      for (var o = 0; o < bytes.length; o += 4) {
        final id = data.getUint32(o, Endian.little);
        counts[id] = (counts[id] ?? 0) + 1;
      }
      for (final e in counts.entries) {
        out.add((quantity: e.value, name: '${e.key}', zone: zone, block: 0, leader: false));
      }
    }
    return out;
  }
}

typedef _Row = ({int quantity, String name, DeckZone zone, int block, bool leader});
