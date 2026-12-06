import 'dart:convert';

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

  /// Der Bereich, den eine Überschrift einleitet. `(null, true)` heißt: Die
  /// Karten darunter gehören nicht ins Deck. `(null, false)` heißt: Die Zeile
  /// ist keine Überschrift.
  static (DeckZone?, bool) _section(String line, Game game) {
    var text = line.trim();
    // „// Sideboard“, „#extra“ und „!side“ (YDK), „SIDEBOARD:“, „Sideboard (15)“.
    text = text.replaceFirst(RegExp(r'^(//|#|!)\s*'), '');
    text = text.replaceFirst(RegExp(r'\s*(\(\d+\))?\s*:?$'), '');
    if (_side.hasMatch(text)) return (DeckZone.side, false);
    if (_extra.hasMatch(text)) return (DeckZone.extra, false);
    if (_main.hasMatch(text)) return (DeckZone.main, false);
    if (game == Game.yugioh && _ygoMain.hasMatch(text)) return (DeckZone.main, false);
    if (_outside.hasMatch(text)) return (null, true);
    return (null, false);
  }

  /// Zerlegt eine Textliste in Karten mit Bereich. Zeilen wie „4 Name“,
  /// „4x Name“ oder „Name“; Set und Nummer am Ende werden abgetrennt.
  /// Überschriften wie „Sideboard“ oder „Extra Deck“ legen den Bereich der
  /// folgenden Karten fest, „SB: 2 Name“ den einer Zeile. Ohne jede
  /// Überschrift gilt bei Magic die Regel von MTGO: Nach einer Leerzeile
  /// folgt das Sideboard, wenn davor ein ganzes Deck steht und danach
  /// höchstens 15 Karten.
  static List<ListCard> parse(String text, Game game) {
    final out = <ListCard>[];
    // Der Block (durch Leerzeilen getrennt), in dem jede Karte steht.
    final blocks = <int>[];
    var zone = DeckZone.main;
    var outside = false;
    var marked = false;
    var block = 0;
    var blank = false;
    for (final raw in const LineSplitter().convert(text)) {
      var line = ScanSession.cleanListLine(raw);
      if (line.isEmpty) {
        blank = true;
        continue;
      }
      final (section, skip) = _section(line, game);
      if (section != null || skip) {
        zone = section ?? zone;
        outside = skip;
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
      out.add((quantity: int.tryParse(m!.group(1) ?? '') ?? 1, name: name, zone: lineZone));
      blocks.add(block);
    }
    if (game == Game.magic && !marked && block == 1) {
      int count(int b) => [for (final (i, c) in out.indexed) if (blocks[i] == b) c.quantity].fold(0, (a, n) => a + n);
      final deck = count(0);
      final rest = count(1);
      // Ein oder zwei einzelne Karten am Ende eines Decks mit 100 Karten
      // sind die Commander, kein Sideboard.
      final leaders = deck + rest == 100 && rest <= 2;
      if (deck >= 40 && rest <= 15 && !leaders) {
        return [
          for (final (i, c) in out.indexed)
            blocks[i] == 1 ? (quantity: c.quantity, name: c.name, zone: DeckZone.side) : c,
        ];
      }
    }
    return out;
  }
}
