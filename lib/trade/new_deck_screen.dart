import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';
import 'deck_formats.dart';
import 'deck_list.dart';
import 'edh_brackets.dart';
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Was auf der Seite „Neues Deck“ gewählt wurde.
class NewDeck {
  const NewDeck({required this.game, required this.name, this.format, this.bracket, this.list = ''});

  final Game game;
  final String name;
  final String? format;
  final int? bracket;

  /// Eingefügte Deckliste, leer, wenn keine.
  final String list;
}

/// Öffnet die Seite „Neues Deck“ und legt das Deck an. Gibt das Deck zurück
/// und ob es noch nach seinem Commander fragen soll (EDH ohne Commander in
/// der eingefügten Liste); null, wenn abgebrochen wurde.
///
/// [game]: das Spiel, auf dem die Stelle schon steht, von der aus das Deck
/// entsteht (Filter der Decks, Auswahl, Scan). Die Seite wählt es vor.
Future<(Deck, bool)?> createDeckFromPage(BuildContext context, TradeStore store, {Game? game}) async {
  final spec = await Navigator.of(context).push<NewDeck>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => NewDeckScreen(suggestedName: 'Deck ${store.deckCount + 1}', game: game),
    ),
  );
  if (spec == null) return null;
  final format = spec.format;
  final deck = store.createDeck(spec.game, spec.name, const [], format: format, bracket: spec.bracket);
  store.addList(deck, DeckList.parse(spec.list, spec.game));
  // EDH: Steht der Commander in der Liste (Arena, Moxfield, MTGO …), gilt
  // er gleich; sonst fragt das Deck nach ihm.
  var askCommander = false;
  if (DeckFormat.byKey(format)?.hasBrackets ?? false) {
    final leaders = DeckList.commanders(spec.list, spec.game);
    if (leaders.isNotEmpty) store.setCommanders(deck, leaders);
    askCommander = leaders.isEmpty;
  }
  return (deck, askCommander);
}

/// Neues Deck anlegen: Spiel, Name, Format (bei EDH das Bracket) und, wer
/// schon eine hat, die Deckliste. Aufgebaut wie die Einstellungen.
class NewDeckScreen extends StatefulWidget {
  const NewDeckScreen({super.key, required this.suggestedName, this.game});

  /// Name, wenn keiner eingegeben wird, etwa „Deck 25“.
  final String suggestedName;

  /// Das vorgewählte Spiel; ohne Angabe das erste der gewählten Spiele.
  final Game? game;

  @override
  State<NewDeckScreen> createState() => _NewDeckScreenState();
}

class _NewDeckScreenState extends State<NewDeckScreen> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _list = TextEditingController();
  late Game _game = activeGames.contains(widget.game) ? widget.game! : activeGames.first;

  /// Leer heißt ohne Format (ein Menü kann null nicht wählen).
  String _format = '';
  int _bracket = 0;

  @override
  void dispose() {
    _name.dispose();
    _list.dispose();
    super.dispose();
  }

  bool get _edh => DeckFormat.byKey(_format)?.hasBrackets ?? false;

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('In der Zwischenablage steht kein Text.', 'There is no text on the clipboard.'))));
      return;
    }
    setState(() => _list.text = _list.text.trim().isEmpty ? text : '${_list.text.trimRight()}\n$text');
  }

  void _done() => Navigator.pop(
        context,
        NewDeck(
          game: _game,
          name: _name.text.trim().isEmpty ? widget.suggestedName : _name.text.trim(),
          format: _format.isEmpty ? null : _format,
          bracket: _edh && _bracket > 0 ? _bracket : null,
          list: _list.text,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _list.text.trim().isEmpty ? 0 : '\n'.allMatches(_list.text.trim()).length + 1;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: tr('Abbrechen', 'Cancel'),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(tr('Neues Deck', 'New deck')),
        actions: [TextButton(onPressed: _done, child: Text(tr('Anlegen', 'Create')))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.xl),
        children: [
          // Bei nur einem Spiel gibt es nichts zu wählen.
          if (onlyGame == null) ...[
            SegmentedButton<Game>(
              showSelectedIcon: false,
              segments: [for (final g in activeGames) ButtonSegment(value: g, label: SegmentLabel(g.label))],
              selected: {_game},
              onSelectionChanged: (sel) => setState(() {
                _game = sel.first;
                _format = '';
                _bracket = 0;
              }),
            ),
            const SizedBox(height: Space.l),
          ],
          Group(
            footer: _format.isEmpty ? DeckFormat.checks : DeckFormat.byKey(_format)?.note,
            children: [
              GroupField(label: 'Name', controller: _name, hint: widget.suggestedName), // l10n-ok
              GroupMenu<String>(
                label: 'Format',
                value: _format,
                items: [
                  ('', tr('Ohne Format', 'No format')),
                  for (final f in DeckFormat.of(_game)) (f.key, f.label),
                ],
                onChanged: (v) => setState(() {
                  _format = v;
                  if (!_edh) _bracket = 0;
                }),
              ),
              if (_edh)
                GroupMenu<int>(
                  label: 'Bracket',
                  value: _bracket,
                  items: [
                    (0, tr('Noch offen', 'Not set yet')),
                    for (final b in CommanderBracket.all) (b.number, b.label),
                  ],
                  onChanged: (v) => setState(() => _bracket = v),
                ),
            ],
          ),
          Group(
            title: tr('Deckliste, wenn du schon eine hast', 'Deck list, if you already have one'),
            // Beispiel und Quellen passen zum Spiel: Yu-Gi-Oh-Listen kommen
            // als YDK-Datei oder ydke-Link.
            footer: _game == Game.yugioh
                ? tr(
                    'Eine Karte pro Zeile, etwa „3 Ash Blossom & Joyous Spring“. YDK-Listen und ydke-Links von '
                        'YGOPRODeck, EDOPro und DuelingBook gehen auch.',
                    'One card per line, such as “3 Ash Blossom & Joyous Spring”. YDK lists and ydke links from '
                        'YGOPRODeck, EDOPro and DuelingBook work too.',
                  )
                : tr(
                    'Eine Karte pro Zeile, etwa „4 Llanowar Elves“. Exporte von Arena, Moxfield, Archidekt und MTGO '
                        'gehen auch${_edh ? ', der Commander wird darin erkannt. Sonst fragt das Deck danach' : ''}.',
                    'One card per line, such as “4 Llanowar Elves”. Exports from Arena, Moxfield, Archidekt and MTGO '
                        'work too${_edh ? ', and the commander is detected in them. Otherwise the deck asks for it' : ''}.',
                  ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
                child: TextField(
                  cursorHeight: Caret.height(context, theme.textTheme.bodyMedium),
                  selectionHeightStyle: Caret.selection,
                  key: const ValueKey('deckliste'),
                  controller: _list,
                  minLines: 5,
                  maxLines: 12,
                  onChanged: (_) => setState(() {}),
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration.collapsed(
                    hintText: _game == Game.yugioh
                        ? '3 Ash Blossom & Joyous Spring\n2 Called by the Grave\n…'
                        : '4 Llanowar Elves\n2 Wall of Omens\n…',
                  ),
                ),
              ),
              GroupRow(
                leading: Icon(Icons.content_paste, size: 22, color: theme.colorScheme.primary),
                title: tr('Aus der Zwischenablage einfügen', 'Paste from clipboard'),
                value: lines == 0 ? null : tr('$lines ${lines == 1 ? 'Zeile' : 'Zeilen'}', lines == 1 ? '1 line' : '$lines lines'),
                action: true,
                onTap: _paste,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
