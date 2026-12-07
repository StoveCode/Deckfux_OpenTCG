import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../library/library_filter.dart';
import '../data/models.dart';
import '../scan/scan_session.dart';
import 'copy_dialogs.dart';
import 'sell_suggestions.dart';
import 'trade_store.dart';

/// Die Seite „Verkaufsvorschlag“: was aus der Bibliothek ab einem Betrag
/// wert ist und sich zu verkaufen lohnt. Ein Tipp merkt eine Karte zum
/// Verkauf vor, mit dem Trend als Preis. Eingestellt wird sie danach im
/// Handel unter „Verkauf“. Karten, die ein Deck braucht, stehen getrennt
/// darunter.
///
/// Schließt mit den Nummern der Einträge, die „Alle vormerken“ angelegt
/// hat; sonst mit null.
class SellSuggestionsScreen extends StatefulWidget {
  const SellSuggestionsScreen({super.key, required this.store});

  final TradeStore store;

  @override
  State<SellSuggestionsScreen> createState() => _SellSuggestionsScreenState();
}

class _SellSuggestionsScreenState extends State<SellSuggestionsScreen> {
  /// Was bei diesem Besuch vorgemerkt wurde: Zeile → Eintrag im Handel. Die
  /// Zeile bleibt mit Haken stehen, ein zweiter Tipp nimmt sie zurück.
  final Map<String, int> _done = {};

  TradeStore get _store => widget.store;

  /// Eintrag der Liste, der nach einem eigenen Betrag fragt.
  static const double _customAmount = -1;

  static String _rowKey(SellSuggestion x) =>
      '${x.entry.id ?? identityHashCode(x.entry)}${x.decks.isEmpty ? '' : '-deck'}';

  static String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  void _toggle(SellSuggestion x) {
    final key = _rowKey(x);
    final sale = _done.remove(key);
    if (sale != null) {
      _store.removeSales([sale]);
    } else {
      _done[key] = _store.offer(x.entry, quantity: x.quantity);
    }
    setState(() {});
  }

  void _planAll(List<SellSuggestion> open) {
    final ids = _store.offerAll(open);
    Navigator.of(context).pop(ids);
  }

  /// Klartext mit Anzahl und englischem Namen, auf Wunsch mit Set.
  Future<void> _copy(List<SellSuggestion> list) async {
    final withSet = await askWithSet(context);
    if (withSet == null || !mounted) return;
    final rows = <String, int>{};
    for (final x in list) {
      final card = x.entry.card;
      final text = withSet && card.setName.isNotEmpty ? '${card.name} (${card.setName})' : card.name;
      rows[text] = (rows[text] ?? 0) + x.quantity;
    }
    await Clipboard.setData(ClipboardData(text: [for (final r in rows.entries) '${r.value} ${r.key}'].join('\n')));
    _toast(tr(
      '${rows.length} ${rows.length == 1 ? 'Zeile' : 'Zeilen'} kopiert.',
      '${rows.length == 1 ? '1 line' : '${rows.length} lines'} copied.',
    ));
  }

  /// Ein eigener Betrag statt einer der Vorgaben.
  Future<void> _askAmount() async {
    final field = TextEditingController();
    final value = await showDialog<double>(
      context: context,
      builder: (context) {
        void done() {
          final v = parseNumber(field.text);
          if (v != null && v >= 0) Navigator.pop(context, v);
        }

        return AlertDialog(
          title: Text(tr('Ab welchem Betrag?', 'From which amount?')),
          content: TextField(
            key: const ValueKey('vorschlag-betrag'), // l10n-ok
            controller: field,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              hintText: formatNumber(_store.sellMin),
              // Euro steht im Englischen vor dem Betrag, im Deutschen dahinter.
              prefixText: appLanguage == AppLanguage.en ? '€ ' : null,
              suffixText: appLanguage == AppLanguage.en ? null : '€',
              helperText: tr('Wert eines Exemplars', 'Value of one copy'),
            ),
            onSubmitted: (_) => done(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(onPressed: done, child: Text(tr('Übernehmen', 'Apply'))),
          ],
        );
      },
    );
    if (value != null) _store.sellMin = value;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final min = _store.sellMin;
        final all = _store.sellSuggestions(ignore: _done.values.toSet());
        // Offen ist, was frei und bei diesem Besuch noch nicht vorgemerkt ist.
        final open = [
          for (final x in all.free)
            if (!_done.containsKey(_rowKey(x))) x,
        ];
        final sum = open.fold<double>(0, (a, x) => a + x.sum);
        final count = open.fold<int>(0, (a, x) => a + x.quantity);
        return Scaffold(
          appBar: AppBar(title: Text(tr('Verkaufsvorschlag', 'Selling suggestions'))),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Oben groß der Wert, wie Bibliothek und Handel.
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('Wert der Vorschläge', 'Value of the suggestions'),
                            style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(formatEuro(sum), style: theme.textTheme.displaySmall),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(_cards(count), style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
              // Der Betrag als ein Chip mit Liste, wie der Ordner in der
              // Bibliothek: Vorgaben wie in deren Filter, dazu ein eigener.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: MenuChip<double>(
                    key: const ValueKey('vorschlag-ab'), // l10n-ok
                    label: LibraryFilter.valueFrom(min),
                    value: min,
                    items: [
                      for (final step in LibraryFilter.valueSteps) (step, LibraryFilter.valueFrom(step)),
                      (_customAmount, tr('Eigener Betrag …', 'Custom amount …')),
                    ],
                    onChanged: (v) {
                      if (v == _customAmount) {
                        _askAmount();
                      } else if (v != null) {
                        _store.sellMin = v;
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: Space.s),
              Expanded(
                child: all.isEmpty
                    ? EmptyState(_emptyText(all, min))
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.l),
                        children: [
                          if (all.free.isNotEmpty)
                            Group(children: [for (final x in all.free) _tile(context, x)])
                          else
                            Padding(
                              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
                              child: Text(
                                tr(
                                  'Ab ${LibraryFilter.euro(min)} ist nichts frei: Diese Karten stecken alle in deinen Decks.',
                                  'Nothing is spare from ${LibraryFilter.euro(min)} up: these cards are all in your decks.',
                                ),
                                style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant),
                              ),
                            ),
                          if (all.inDecks.isNotEmpty)
                            Group(
                              title: tr('In deinen Decks', 'In your decks'),
                              children: [for (final x in all.inDecks) _tile(context, x)],
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: Space.l),
                            child: Text(
                              [
                                tr(
                                  'Tippe auf eine Karte, um sie vorzumerken. Der Preis ist der Trend bei Cardmarket; '
                                      'eingestellt wird sie danach im Handel unter „Verkauf“.',
                                  'Tap a card to plan it for sale. The price is the Cardmarket trend; you list it '
                                      'afterwards from Trade under “Sales”.',
                                ),
                                if (all.planned > 0)
                                  tr(
                                    '${_cards(all.planned)} ab ${LibraryFilter.euro(min)} ${all.planned == 1 ? 'ist' : 'sind'} schon vorgemerkt.',
                                    '${_cards(all.planned)} from ${LibraryFilter.euro(min)} up ${all.planned == 1 ? 'is' : 'are'} already planned.',
                                  ),
                              ].join(' '),
                              style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
          bottomNavigationBar: all.free.isEmpty
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('vorschlag-alle'), // l10n-ok
                            onPressed: open.isEmpty ? null : () => _planAll(open),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(tr('Alle vormerken', 'Plan all')),
                            ),
                          ),
                        ),
                        const SizedBox(width: Space.s),
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('vorschlag-kopieren'), // l10n-ok
                            onPressed: () => _copy(all.free),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(tr('Liste kopieren', 'Copy list')),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  String _emptyText(SellSuggestions all, double min) {
    if (_store.libraryIsEmpty) {
      return tr(
        'Deine Bibliothek ist noch leer. Scanne Karten, dann zeigt Deckfux hier, was sich zu verkaufen lohnt.',
        'Your library is still empty. Scan cards and Deckfux shows here what is worth selling.',
      );
    }
    if (all.planned > 0) {
      return tr(
        'Alles ab ${LibraryFilter.euro(min)} ist schon zum Verkauf vorgemerkt.',
        'Everything from ${LibraryFilter.euro(min)} up is already planned for sale.',
      );
    }
    return [
      tr(
        'Keine Karte deiner Bibliothek ist ${LibraryFilter.euro(min)} oder mehr wert.',
        'No card in your library is worth ${LibraryFilter.euro(min)} or more.',
      ),
      if (min > LibraryFilter.valueSteps.first) tr('Wähle oben einen kleineren Betrag.', 'Choose a smaller amount above.'),
      if (all.unpriced > 0)
        tr(
          '${_cards(all.unpriced)} ${all.unpriced == 1 ? 'hat' : 'haben'} noch keinen Preis.',
          '${_cards(all.unpriced)} ${all.unpriced == 1 ? 'has' : 'have'} no price yet.',
        ),
    ].join(' ');
  }

  Widget _tile(BuildContext context, SellSuggestion x) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final SessionEntry e = x.entry;
    final card = e.shown;
    final done = _done.containsKey(_rowKey(x));
    final details = [
      card.setCode ?? card.setName,
      ?e.rarity,
      e.condition,
      e.language,
      if (e.foil) 'Foil',
    ].where((t) => t.isNotEmpty).join(' · ');
    return Semantics(
      button: true,
      selected: done,
      hint: done ? tr('Vormerkung zurücknehmen', 'Undo planning') : tr('Zum Verkauf vormerken', 'Plan to sell'),
      child: InkWell(
        key: ValueKey('vorschlag-${_rowKey(x)}'),
        onTap: () => _toggle(x),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.s, Space.s),
          child: Row(
            children: [
              CardImage(url: card.imageUrl, width: 40),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(card.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                    Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    if (x.decks.isNotEmpty)
                      Text(
                        x.decks.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: Space.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatEuro(x.sum), style: theme.textTheme.titleMedium),
                  if (x.quantity > 1)
                    Text('${x.quantity} × ${formatEuro(x.unit)}', style: theme.textTheme.bodySmall),
                ],
              ),
              const SizedBox(width: Space.s),
              // Der Kreis zeigt, was ein Tipp tut: vormerken oder zurücknehmen.
              Icon(
                done ? Icons.check_circle : Icons.add_circle_outline,
                color: done ? s.primary : s.onSurfaceVariant,
              ),
              const SizedBox(width: Space.xs),
            ],
          ),
        ),
      ),
    );
  }
}
