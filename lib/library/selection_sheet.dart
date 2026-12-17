import 'package:flutter/material.dart';

import '../core/grouped.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../scan/scan_target.dart';
import '../trade/new_deck_screen.dart';
import '../trade/trade_store.dart';
import 'rarity_picker.dart';

/// „12 Karten“.
String selectionCards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

/// Was sich mit der Auswahl sonst noch tun lässt (Knopf „Mehr“): ins Deck
/// legen, zum Verkauf vormerken, teilen, exportieren, entfernen. Gibt 'deck',
/// 'sell', 'share', 'export' oder 'remove' zurück, null beim Schließen.
Future<String?> showSelectionMore(BuildContext context, {required int cards}) => showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        // Befehle als grüne Zeilen wie im Blatt einer Karte, Entfernen rot.
        final command = theme.colorScheme.primary;
        return SheetBody(
          title: selectionCards(cards),
          children: [
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('auswahl-deck'), // l10n-ok
                  leading: Icon(Icons.layers_outlined, size: 22, color: command),
                  title: tr('Ins Deck legen', 'Add to deck'),
                  subtitle: tr(
                    'Was dort schon steht, kommt nicht doppelt hinein',
                    'What is already listed there is not added twice',
                  ),
                  action: true,
                  onTap: () => Navigator.pop(context, 'deck'),
                ),
                GroupRow(
                  key: const ValueKey('auswahl-vormerken'), // l10n-ok
                  leading: Icon(Icons.sell_outlined, size: 22, color: command),
                  title: tr('Zum Verkauf vormerken', 'Plan to sell'),
                  subtitle: tr('Stehen danach im Handel unter Verkauf', 'They then appear in Trade under Sales'),
                  action: true,
                  onTap: () => Navigator.pop(context, 'sell'),
                ),
                GroupRow(
                  key: const ValueKey('auswahl-teilen'), // l10n-ok
                  leading: Icon(
                    theme.platform == TargetPlatform.iOS ? Icons.ios_share : Icons.share_outlined,
                    size: 22,
                    color: command,
                  ),
                  title: tr('Teilen', 'Share'),
                  subtitle: tr('Als Datei für Browser und Deckfux', 'As a file for browsers and Deckfux'),
                  action: true,
                  onTap: () => Navigator.pop(context, 'share'),
                ),
                GroupRow(
                  key: const ValueKey('auswahl-exportieren'), // l10n-ok
                  leading: Icon(Icons.file_upload_outlined, size: 22, color: command),
                  title: tr('Exportieren', 'Export'),
                  subtitle: tr('Als Text kopieren oder als CSV-Datei', 'Copy as text or as a CSV file'),
                  action: true,
                  onTap: () => Navigator.pop(context, 'export'),
                ),
              ],
            ),
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('auswahl-entfernen'), // l10n-ok
                  leading: Icon(Icons.delete_outline, size: 22, color: theme.colorScheme.error),
                  title: tr('Entfernen', 'Remove'),
                  destructive: true,
                  onTap: () => Navigator.pop(context, 'remove'),
                ),
              ],
            ),
          ],
        );
      },
    );

/// Blatt „Ins Deck legen“: die Decks, in die Karten der Auswahl passen, mit
/// der Zahl der Karten, die dazukämen, und „Neues Deck“. Gibt das gewählte
/// Deck zurück.
Future<Deck?> showSelectionDecks(
  BuildContext context, {
  required TradeStore trade,
  required List<SessionEntry> entries,
}) =>
    showModalBottomSheet<Deck>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final s = Theme.of(context).colorScheme;
        final picked = {for (final e in entries) e.card.game};
        final decks = [
          for (final d in scanDecks(trade))
            if (picked.contains(d.game)) d,
        ];
        final games = {for (final d in decks) d.game};
        return SheetBody(
          title: tr('Ins Deck legen', 'Add to deck'),
          children: [
            Group(
              children: [
                for (final d in decks)
                  GroupRow(
                    key: ValueKey('auswahl-deck-${d.id}'), // l10n-ok
                    leading: const Icon(Icons.layers_outlined, size: 22),
                    title: d.name,
                    subtitle: [
                      // Das Spiel steht nur dabei, wenn es etwas unterscheidet.
                      if (games.length > 1) d.game.label,
                      cardsCount(trade.cardCount(d) + trade.cardCount(d, side: true)),
                    ].join(' · '),
                    value: switch (trade.planFill(d, entries).added) {
                      0 => tr('schon drin', 'already in'),
                      final n => '+$n',
                    },
                    chevron: false,
                    onTap: () => Navigator.pop(context, d),
                  ),
                GroupRow(
                  key: const ValueKey('auswahl-deck-neu'), // l10n-ok
                  leading: Icon(Icons.add, size: 22, color: s.primary),
                  title: tr('Neues Deck', 'New deck'),
                  action: true,
                  onTap: () async {
                    final made = await createDeckFromPage(
                      context,
                      trade,
                      game: picked.length == 1 ? picked.single : null,
                    );
                    if (made != null && context.mounted) Navigator.pop(context, made.$1);
                  },
                ),
              ],
            ),
          ],
        );
      },
    );

/// Das Blatt der Mehrfachauswahl in der Bibliothek (Stove, 12.12.2026:
/// mehrere Karten auswählen und gemeinsam einstellen, was man sonst bei
/// jeder einzeln macht): Zustand, Sprache, Foil, Seltenheit, Proxy und
/// Einkaufspreis, dieselben Zeilen wie im Blatt einer Karte. Jede Änderung
/// gilt sofort für alle gewählten Karten. Der Ordner hat unten in der
/// Bibliothek seinen eigenen Knopf.
///
/// [selected] ist die Auswahl der Bibliothek. Gehen Einträge durch eine
/// Änderung ineinander auf, stehen danach die Einträge darin, in denen die
/// Karten liegen; [onChanged] meldet es der Seite.
Future<void> showSelectionSheet(
  BuildContext context, {
  required ScanSession library,
  required Set<SessionEntry> selected,
  required VoidCallback onChanged,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _SelectionSheet(library: library, selected: selected, onChanged: onChanged),
    );

class _SelectionSheet extends StatefulWidget {
  const _SelectionSheet({required this.library, required this.selected, required this.onChanged});

  final ScanSession library;
  final Set<SessionEntry> selected;
  final VoidCallback onChanged;

  @override
  State<_SelectionSheet> createState() => _SelectionSheetState();
}

class _SelectionSheetState extends State<_SelectionSheet> {
  late final TextEditingController _price;

  /// Die Einkaufspreise beim Öffnen, je Nummer des Eintrags, und ob sie
  /// verschieden waren. Das Feld schreibt bei jedem Tastendruck: Wer eine
  /// versehentliche Ziffer unter „Verschieden“ wieder löscht, bekommt die
  /// eigenen Preise zurück, statt dass alle gewählten Karten ihren verlieren.
  /// Beim Öffnen festgehalten, nicht erst beim ersten Lesen: Dann stünde
  /// schon die getippte Ziffer darin.
  late final Map<int, double?> _paidBefore;
  late final bool _mixedBefore;

  ScanSession get _lib => widget.library;

  List<SessionEntry> get _list => widget.selected.toList();

  /// Der Wert, wenn alle ihn teilen, sonst null. Die zweite Angabe sagt,
  /// ob sie sich einig sind (auch darin, keinen zu haben).
  static (T?, bool) _shared<T>(Iterable<T?> values) {
    final set = values.toSet();
    return set.length == 1 ? (set.single, true) : (null, false);
  }

  @override
  void initState() {
    super.initState();
    _paidBefore = {for (final e in _list) if (e.id != null) e.id!: e.buyPrice};
    _mixedBefore = _paidBefore.values.toSet().length > 1;
    final (paid, same) = _shared([for (final e in _list) e.buyPrice]);
    _price = TextEditingController(text: same && paid != null ? formatNumber(paid) : '');
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  /// Ändert die gewählten Karten, mit [only] nur die passenden. Danach
  /// stehen in der Auswahl die Einträge, in denen die Karten liegen.
  void _apply(void Function(SessionEntry e) change, {bool Function(SessionEntry e)? only}) {
    final touched = [for (final e in _list) if (only == null || only(e)) e];
    if (touched.isEmpty) return;
    final rest = [for (final e in _list) if (!touched.contains(e)) e];
    final now = _lib.changeAll(touched, change);
    widget.selected
      ..clear()
      ..addAll(rest)
      ..addAll(now);
    widget.onChanged();
    if (mounted) setState(() {});
  }

  static int _count(Iterable<SessionEntry> list) => list.fold(0, (n, e) => n + e.quantity);

  Future<void> _chooseRarity(List<SessionEntry> ygo) async {
    final (rarity, same) = _shared([for (final e in ygo) e.rarity]);
    // Vorn die Seltenheiten, die es in den Sets der Auswahl gibt.
    final inSets = <String>[];
    for (final e in ygo.take(200)) {
      for (final r in _lib.rarities?.localSetRarities(e.card) ?? const <String>[]) {
        if (!inSets.contains(r)) inSets.add(r);
      }
    }
    final pick = await pickRarityFrom(context, first: inSets, current: same ? rarity : null, mixed: !same);
    if (pick == null) return;
    _apply((e) => e.rarity = pick.isEmpty ? null : pick, only: (e) => e.card.game == Game.yugioh);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list.isEmpty) {
      // Nichts mehr gewählt: Das Blatt schließt sich.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.maybePop(context);
      });
      return const SizedBox.shrink();
    }
    final mixed = tr('Verschieden', 'Mixed');
    final magic = [for (final e in list) if (e.card.game == Game.magic) e];
    final ygo = [for (final e in list) if (e.card.game == Game.yugioh) e];
    final bothGames = magic.isNotEmpty && ygo.isNotEmpty;
    final total = _count(list);

    final (condition, _) = _shared([for (final e in list) e.condition]);
    final (language, _) = _shared([for (final e in list) cardLanguages.contains(e.language) ? e.language : 'EN']);
    final (rarity, sameRarity) = _shared([for (final e in ygo) e.rarity]);
    final (_, samePrice) = _shared([for (final e in list) e.buyPrice]);

    // Foil: Drucke, die es nur als Foil gibt, lassen keine Wahl.
    final foilFree = [for (final e in magic) if (!e.card.foilOnly) e];
    final foils = _count(magic.where((e) => e.isFoil));
    final proxies = _count(list.where((e) => e.proxy));

    return SheetBody(
      title: tr('${selectionCards(total)} bearbeiten', 'Edit ${selectionCards(total)}'),
      children: [
        Group(
          children: [
            GroupMenu<String>(
              key: const ValueKey('auswahl-zustand'), // l10n-ok
              label: tr('Zustand', 'Condition'),
              value: condition ?? mixed,
              items: [for (final c in cardConditions) (c, c)],
              onChanged: (v) => _apply((e) => e.condition = v),
            ),
            GroupMenu<String>(
              key: const ValueKey('auswahl-sprache'), // l10n-ok
              label: tr('Sprache', 'Language'),
              value: language ?? mixed,
              items: [for (final c in cardLanguages) (c, c)],
              onChanged: (v) => _apply((e) {
                e.language = v;
                // Yu-Gi-Oh: Der Druckcode folgt der Sprache (DE oder EN).
                _lib.matchCodeToLanguage(e);
              }),
            ),
            if (magic.isNotEmpty)
              GroupSwitch(
                key: const ValueKey('auswahl-foil'), // l10n-ok
                title: 'Foil',
                subtitle: [
                  if (bothGames) tr('Gilt für die Magic-Karten', 'Applies to the Magic cards'),
                  if (foilFree.isEmpty)
                    tr('Diese Versionen gibt es nur als Foil', 'These versions only exist in foil')
                  else if (foils > 0 && foils < _count(magic))
                    tr('$foils von ${_count(magic)} sind Foil', '$foils of ${_count(magic)} are foil'),
                ].join(' · ').ifNotEmpty,
                value: foils == _count(magic),
                onChanged: foilFree.isEmpty
                    ? null
                    : (v) => _apply((e) => e.foil = v, only: (e) => e.card.game == Game.magic && !e.card.foilOnly),
              ),
            if (ygo.isNotEmpty)
              GroupRow(
                key: const ValueKey('auswahl-seltenheit'), // l10n-ok
                title: tr('Seltenheit', 'Rarity'),
                subtitle: bothGames ? tr('Gilt für die Yu-Gi-Oh-Karten', 'Applies to the Yu-Gi-Oh cards') : null,
                value: !sameRarity ? mixed : rarity ?? tr('Keine Angabe', 'Not specified'),
                onTap: () => _chooseRarity(ygo),
              ),
            GroupSwitch(
              key: const ValueKey('auswahl-proxy'), // l10n-ok
              title: 'Proxy',
              subtitle: proxies > 0 && proxies < total
                  ? tr('$proxies von $total sind Proxys', '$proxies of $total are proxies')
                  : tr('Nicht verkaufbar, zählt nicht zum Wert', 'Not for sale, not counted in the value'),
              value: proxies == total,
              onChanged: (v) => _apply((e) => e.proxy = v),
            ),
            GroupField(
              key: const ValueKey('auswahl-einkaufspreis'), // l10n-ok
              label: tr('Einkaufspreis', 'Purchase price'),
              controller: _price,
              number: true,
              // Euro steht im Englischen vor dem Betrag, im Deutschen dahinter.
              prefix: appLanguage == AppLanguage.en ? '€' : null,
              suffix: appLanguage == AppLanguage.en ? null : '€',
              hint: samePrice ? formatNumber(0) : mixed,
              // Dasselbe Wort wie im Blatt einer Karte und im Handel.
              subtitle: tr('pro Stück', 'per copy'),
              onChanged: (v) {
                final p = parseNumber(v);
                // Ein geleertes Feld unter „Verschieden“ heißt: wie vorher.
                // Mit einem gemeinsamen Preis leert es ihn wie bisher.
                _apply((e) => e.buyPrice = p ?? (_mixedBefore && _paidBefore.containsKey(e.id) ? _paidBefore[e.id] : null));
              },
            ),
          ],
        ),
      ],
    );
  }
}

extension on String {
  /// Der Text, oder null, wenn er leer ist.
  String? get ifNotEmpty => isEmpty ? null : this;
}
