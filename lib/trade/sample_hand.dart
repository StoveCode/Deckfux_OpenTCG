import 'dart:math';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';
import 'trade_store.dart';

/// Eine Karte auf der Probehand.
typedef HandCard = ({String name, String? imageUrl});

/// Mischt ein Deck und zieht eine Starthand: sieben Karten bei Magic, fünf
/// bei Yu-Gi-Oh. Danach lassen sich weitere Karten ziehen. Der Mulligan
/// folgt der Regel von Magic: neu mischen, wieder die volle Hand ziehen und
/// für jeden Mulligan eine Karte unter die Bibliothek legen.
class SampleHand {
  SampleHand(Iterable<HandCard> deck, {required this.size, Random? random})
      : _deck = deck.toList(),
        _random = random ?? Random() {
    deal();
  }

  /// Größe der Starthand eines Spiels.
  static int sizeFor(Game game) => game == Game.magic ? 7 : 5;

  /// Die Karten, die gemischt werden: das Hauptdeck, jede Karte so oft, wie
  /// sie darin steht. Sideboard und Extra Deck bleiben draußen, ebenso der
  /// Commander, der nicht im Deck liegt.
  static List<HandCard> cardsOf(Iterable<DeckLine> lines, String? Function(DeckLine line) imageOf) => [
        for (final l in lines)
          if (l.zone == DeckZone.main && !l.commander)
            for (var i = 0; i < l.quantity; i++) (name: l.name, imageUrl: imageOf(l)),
      ];

  final List<HandCard> _deck;
  final Random _random;
  final int size;

  /// Oben liegt die letzte Karte der Liste.
  List<HandCard> _library = [];
  final List<HandCard> hand = [];

  int mulligans = 0;

  /// So viele Karten der Hand müssen nach einem Mulligan noch unter die
  /// Bibliothek.
  int toBottom = 0;

  int get deckSize => _deck.length;
  int get librarySize => _library.length;

  /// Reicht das Deck für eine Starthand?
  bool get playable => _deck.length >= size;

  bool get canDraw => _library.isNotEmpty && toBottom == 0;
  bool get canMulligan => playable && mulligans < size && toBottom == 0;

  void _shuffleAndDraw() {
    _library = [..._deck]..shuffle(_random);
    hand.clear();
    for (var i = 0; i < size && _library.isNotEmpty; i++) {
      hand.add(_library.removeLast());
    }
  }

  /// Neue Starthand, als begänne das Spiel von vorn.
  void deal() {
    mulligans = 0;
    toBottom = 0;
    _shuffleAndDraw();
  }

  void draw() {
    if (canDraw) hand.add(_library.removeLast());
  }

  void mulligan() {
    if (!canMulligan) return;
    mulligans++;
    _shuffleAndDraw();
    toBottom = mulligans;
  }

  /// Legt die Karte an Stelle [index] der Hand unter die Bibliothek.
  void bottom(int index) {
    if (toBottom == 0 || index < 0 || index >= hand.length) return;
    _library.insert(0, hand.removeAt(index));
    toBottom--;
  }
}

/// Probehand eines Decks: Starthand ziehen, neu ziehen, weitere Karten
/// ziehen, bei Magic auch Mulligan.
class SampleHandScreen extends StatefulWidget {
  const SampleHandScreen({super.key, required this.game, required this.cards, this.random});

  final Game game;
  final List<HandCard> cards;

  /// Für Tests: ein fester Zufall.
  final Random? random;

  @override
  State<SampleHandScreen> createState() => _SampleHandScreenState();
}

class _SampleHandScreenState extends State<SampleHandScreen> {
  late final SampleHand _hand =
      SampleHand(widget.cards, size: SampleHand.sizeFor(widget.game), random: widget.random);

  bool get _magic => widget.game == Game.magic;

  String get _status {
    final n = _hand.hand.length;
    final left = _hand.librarySize;
    return tr(
      '$n ${n == 1 ? 'Karte' : 'Karten'} auf der Hand · $left im Deck',
      '${n == 1 ? '1 card' : '$n cards'} in hand · $left in the deck',
    );
  }

  String get _bottomHint {
    final n = _hand.toBottom;
    return tr(
      'Mulligan ${_hand.mulligans}: Tippe ${n == 1 ? 'eine Karte' : '$n Karten'} an, die unter das Deck '
          '${n == 1 ? 'kommt' : 'kommen'}.',
      'Mulligan ${_hand.mulligans}: tap ${n == 1 ? 'one card' : '$n cards'} to put on the bottom of the deck.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final title = AppBar(title: Text(tr('Probehand', 'Sample hand')));
    if (!_hand.playable) {
      final size = _hand.size;
      return Scaffold(
        appBar: title,
        body: EmptyState(
          tr(
            'Für eine Starthand braucht das ${DeckZone.main.label(widget.game)} mindestens $size Karten.',
            'A starting hand needs at least $size cards in the ${DeckZone.main.label(widget.game)}.',
          ),
        ),
      );
    }
    Widget button(String key, String label, VoidCallback? onPressed, {bool filled = false}) {
      final text = FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, softWrap: false));
      return Expanded(
        child: filled
            ? FilledButton(key: ValueKey(key), onPressed: onPressed, child: text)
            : OutlinedButton(key: ValueKey(key), onPressed: onPressed, child: text),
      );
    }

    return Scaffold(
      appBar: title,
      body: LayoutBuilder(
        builder: (context, box) {
          const gap = Space.s;
          final columns = (box.maxWidth / 110).floor().clamp(4, 8);
          final width = (box.maxWidth - 2 * Space.l - (columns - 1) * gap) / columns;
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
            children: [
              Text(
                _hand.toBottom > 0 ? _bottomHint : _status,
                key: const ValueKey('hand-status'),
                style: theme.textTheme.bodyMedium?.copyWith(color: _hand.toBottom > 0 ? s.tertiary : s.onSurfaceVariant),
              ),
              const SizedBox(height: Space.m),
              Wrap(
                spacing: gap,
                runSpacing: Space.m,
                children: [
                  for (final (i, c) in _hand.hand.indexed)
                    SizedBox(
                      width: width,
                      child: Semantics(
                        label: c.name,
                        button: _hand.toBottom > 0,
                        excludeSemantics: true,
                        child: GestureDetector(
                          key: ValueKey('hand-$i'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _hand.toBottom > 0 ? () => setState(() => _hand.bottom(i)) : null,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              CardImage(url: c.imageUrl, width: width),
                              const SizedBox(height: Space.xs),
                              Text(
                                c.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
          child: Row(
            children: [
              button('hand-neu', tr('Neue Hand', 'New hand'), () => setState(_hand.deal), filled: true),
              if (_magic) ...[
                const SizedBox(width: Space.s),
                button('hand-mulligan', 'Mulligan', _hand.canMulligan ? () => setState(_hand.mulligan) : null),
              ],
              const SizedBox(width: Space.s),
              button('hand-ziehen', tr('Karte ziehen', 'Draw a card'), _hand.canDraw ? () => setState(_hand.draw) : null),
            ],
          ),
        ),
      ),
    );
  }
}
