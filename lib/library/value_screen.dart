import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'value_chart.dart';
import 'value_history.dart';

/// Zeitraum, über den die Seite „Wert“ vergleicht.
enum ValueRange {
  week(7),
  month(30),
  year(365),
  all(null);

  const ValueRange(this.days);

  /// Tage zurück; null heißt von Anfang an.
  final int? days;

  String get label => switch (this) {
        ValueRange.week => tr('7 Tage', '7 days'),
        ValueRange.month => tr('30 Tage', '30 days'),
        ValueRange.year => tr('1 Jahr', '1 year'),
        ValueRange.all => tr('Alles', 'All'),
      };
}

/// Farbe für Gewinn und Verlust: das Grün der App für ein Plus, Rot für ein
/// Minus, Grau für keine Änderung.
Color gainColor(BuildContext context, num v) {
  final s = Theme.of(context).colorScheme;
  return v > 0 ? s.primary : v < 0 ? s.error : s.onSurfaceVariant;
}

/// Betrag mit Vorzeichen: „+3,20 €“, „−0,50 €“.
String formatGain(double v) => signed(v, formatEuro(v.abs()));

/// Die Seite „Wert“: wie sich der Wert der Sammlung entwickelt hat, welche
/// Karten gestiegen und gefallen sind und was jede Karte mit Einkaufspreis
/// seit dem Kauf gewonnen oder verloren hat. Man erreicht sie über den Wert
/// oben in der Bibliothek.
class ValueScreen extends StatefulWidget {
  const ValueScreen({super.key, required this.library, required this.history, this.game, this.onOpenEntry});

  final ScanSession library;
  final ValueHistory history;

  /// Das Spiel, das beim Öffnen gewählt ist; null heißt alle.
  final Game? game;

  /// Öffnet die Karte, wie die Bibliothek sie zeigt.
  final void Function(SessionEntry entry)? onOpenEntry;

  @override
  State<ValueScreen> createState() => _ValueScreenState();
}

class _ValueScreenState extends State<ValueScreen> {
  late Game? _game = widget.game;
  ValueRange _range = ValueRange.month;

  /// Der Tag unter dem Finger im Verlauf; null, wenn keiner gewählt ist.
  final ValueNotifier<ValuePoint?> _scrub = ValueNotifier(null);

  List<Game> _games = const [];
  List<SessionEntry> _entries = const [];

  /// Proxys des gewählten Spiels: Sie zählen nicht mit, der Kopf sagt es.
  int _proxies = 0;
  List<ValuePoint> _points = const [];
  List<Mover> _movers = const [];
  List<Holding> _holdings = const [];
  DateTime? _firstDay;

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    widget.library.removeListener(_changed);
    _scrub.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(_load);
  }

  /// Liest alles, was die Seite zeigt. Vorher kommt der Stand von heute in
  /// den Verlauf, damit der letzte Punkt zum Wert oben passt.
  void _load() {
    final lib = widget.library;
    widget.history.record(lib);
    _games = gamesToFilter(lib.entries.map((e) => e.card.game));
    if (_game != null && (_games.length < 2 || !_games.contains(_game))) _game = null;
    // Proxys gehören nicht zum Wert der Sammlung.
    _entries = [
      for (final e in lib.entries)
        if ((_game == null || e.card.game == _game) && !e.proxy) e,
    ];
    _proxies = lib.entries
        .where((e) => (_game == null || e.card.game == _game) && e.proxy)
        .fold(0, (n, e) => n + e.quantity);
    final now = DateTime.now();
    final days = _range.days;
    final from = days == null ? null : DateTime(now.year, now.month, now.day - days);
    // Der Verlauf der Karten, die heute da sind: Hinzufügen und Entfernen
    // zählen nicht als Gewinn oder Verlust.
    _points = widget.history.holdingsSeries(
      _entries,
      _game != null ? [_game!] : Game.values.where(gameShown),
      from: from,
    );
    _movers = widget.history.movers(_entries, from: from);
    // Die größte Wirkung zuerst, gleich ob Gewinn oder Verlust.
    _holdings = ValueHistory.holdings(_entries)..sort((a, b) => b.gain.abs().compareTo(a.gain.abs()));
    _firstDay = widget.history.firstDay;
    _scrub.value = null;
  }

  void _open(SessionEntry e) => widget.onOpenEntry?.call(e);

  String _detail(SessionEntry e, int quantity, double before, double now) => [
        if (quantity > 1) '$quantity×',
        '${formatEuro(before)} → ${formatEuro(now)}',
        if (e.isFoil) 'Foil',
        ?(e.card.setCode ?? (e.card.setName.isEmpty ? null : e.card.setName)),
      ].join(' · ');

  Widget _moverRow(Mover m) => ValueRow(
        key: ValueKey('bewegung-${m.entry.card.cardmarketId}-${m.entry.isFoil}'),
        card: m.entry.shown,
        detail: _detail(m.entry, m.quantity, m.before, m.now),
        amount: m.change,
        share: m.share,
        onTap: widget.onOpenEntry == null ? null : () => _open(m.entry),
      );

  Widget _holdingRow(Holding h) => ValueRow(
        key: ValueKey('kauf-${h.entry.id ?? identityHashCode(h.entry)}'),
        card: h.entry.shown,
        detail: _detail(h.entry, h.quantity, h.buy, h.unit),
        amount: h.gain,
        share: h.share,
        onTap: widget.onOpenEntry == null ? null : () => _open(h.entry),
      );

  List<Mover> get _winners => [for (final m in _movers) if (m.change > 0) m];
  List<Mover> get _losers => [for (final m in _movers.reversed) if (m.change < 0) m];

  /// Höchstens fünf Zeilen; gibt es mehr, führt die letzte Zeile zu allen.
  /// [all] liefert die Liste jedes Mal frisch: Die Seite mit allen Zeilen
  /// bleibt richtig, wenn sich darunter die Bibliothek ändert.
  List<Widget> _preview<T>(String title, List<T> Function() all, Widget Function(T) row) {
    final now = all();
    return [
      for (final x in now.take(5)) row(x),
      if (now.length > 5)
        GroupRow(
          title: tr('Alle ${now.length} anzeigen', 'Show all ${now.length}'),
          action: true,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => _AllRowsScreen(
              title: title,
              changes: widget.library,
              rows: () => [for (final x in all()) row(x)],
            ),
          )),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final value = ScanSession.valueOf(_entries);
    final cards = _entries.fold<int>(0, (n, e) => n + e.quantity);
    final winners = _winners, losers = _losers;
    final since = _movers.isEmpty ? null : _movers.map((m) => m.since).reduce((a, b) => a.isBefore(b) ? a : b);
    final sinceNote = since == null
        ? null
        : tr(
            'Preis je Karte am ${formatDate(since)} und heute, mal Stückzahl.',
            'Price per card on ${formatDate(since)} and today, times the number of copies.',
          );
    final paid = _holdings.fold<double>(0, (n, h) => n + h.paid);
    final worth = _holdings.fold<double>(0, (n, h) => n + h.value);
    final gain = worth - paid;
    final bought = _holdings.fold<int>(0, (n, h) => n + h.quantity);
    final today = DateUtils.dateOnly(DateTime.now());
    final young = _firstDay == null || today.difference(_firstDay!).inDays < 7;
    // Erst ein Verlauf, der über die kürzeste Wahl hinausreicht, braucht
    // sie: Vorher zeigt jeder Zeitraum dasselbe, wie im Preisverlauf einer
    // Karte.
    final choose = _firstDay != null && today.difference(_firstDay!).inDays > ValueRange.week.days!;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Wert', 'Value'))),
      body: widget.library.entries.isEmpty
          ? EmptyState(tr(
              'Noch keine Karte in der Bibliothek.\nSobald Karten da sind, steht hier ihr Wert im Verlauf.',
              'No cards in the library yet.\nOnce there are cards, their value over time appears here.',
            ))
          : ListView(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xl),
              children: [
                if (_games.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.m),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: Space.s,
                        children: [
                          for (final g in <Game?>[null, ..._games])
                            ChoiceChip(
                              label: Text(g?.label ?? tr('Alle', 'All')),
                              selected: _game == g,
                              onSelected: (_) => setState(() {
                                _game = g;
                                _load();
                              }),
                            ),
                        ],
                      ),
                    ),
                  ),
                ValueListenableBuilder<ValuePoint?>(
                  valueListenable: _scrub,
                  builder: (context, picked, _) => _Head(
                    label: picked == null ? tr('Wert der Sammlung', 'Collection value') : formatDate(picked.day),
                    value: picked?.value ?? value,
                    line: picked != null
                        ? _Line(_cards(picked.cards), s.onSurfaceVariant)
                        : _changeLine(context),
                    // Die Bibliothek nennt die Proxys mit: Hier steht, dass
                    // sie fehlen, statt ohne Erklärung weniger Karten.
                    cards: picked == null
                        ? (_proxies > 0
                            ? tr('${_cards(cards)} ohne Proxys', '${_cards(cards)} without proxies')
                            : _cards(cards))
                        : null,
                  ),
                ),
                const SizedBox(height: Space.m),
                ValueChart(
                  points: _points,
                  // Ein einzelner Punkt braucht keine volle Höhe.
                  height: _points.length < 2 ? 88 : 168,
                  onScrub: (p) => _scrub.value = p,
                ),
                if (choose) ...[
                  const SizedBox(height: Space.m),
                  SegmentedButton<ValueRange>(
                    showSelectedIcon: false,
                    segments: [
                      for (final r in ValueRange.values)
                        ButtonSegment(value: r, label: SegmentLabel(r.label)),
                    ],
                    selected: {_range},
                    onSelectionChanged: (v) => setState(() {
                      _range = v.first;
                      _load();
                    }),
                  ),
                ],
                if (young)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s),
                    child: Text(
                      tr(
                        'Der Verlauf wächst mit jedem Tag, an dem du Deckfux öffnest. Ältere Werte gibt es nicht: '
                            'Cardmarket nennt nur die Preise von heute.',
                        'The history grows with every day you open Deckfux. There are no older values: '
                            'Cardmarket only publishes today\'s prices.',
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: Space.xl),
                if (_movers.isEmpty)
                  Group(
                    title: tr('Gewinner und Verlierer', 'Winners and losers'),
                    children: [
                      _Note(_firstDay == null || !_firstDay!.isBefore(today)
                          ? tr(
                              'Ab morgen steht hier, welche deiner Karten gestiegen und welche gefallen sind.',
                              'From tomorrow, this shows which of your cards went up and which went down.',
                            )
                          : tr(
                              'In diesem Zeitraum hat sich kein Preis deiner Karten geändert.',
                              'None of your cards changed in price in this period.',
                            )),
                    ],
                  ),
                if (winners.isNotEmpty)
                  Group(
                    title: tr('Gewinner', 'Winners'),
                    footer: losers.isEmpty ? sinceNote : null,
                    children: _preview(tr('Gewinner', 'Winners'), () => _winners, _moverRow),
                  ),
                if (losers.isNotEmpty)
                  Group(
                    title: tr('Verlierer', 'Losers'),
                    footer: sinceNote,
                    children: _preview(tr('Verlierer', 'Losers'), () => _losers, _moverRow),
                  ),
                if (_holdings.isEmpty)
                  Group(
                    title: tr('Gewinn und Verlust seit Kauf', 'Gain and loss since purchase'),
                    children: [
                      _Note(tr(
                        'Trage bei einer Karte in der Bibliothek den Einkaufspreis ein. Dann steht hier, was sie seit dem Kauf '
                            'gewonnen oder verloren hat.',
                        'Enter the purchase price of a card in the library. This then shows what it has gained or lost '
                            'since you bought it.',
                      )),
                    ],
                  )
                else ...[
                  Group(
                    title: tr('Gewinn und Verlust seit Kauf', 'Gain and loss since purchase'),
                    footer: tr(
                      '$bought von $cards ${cards == 1 ? 'Karte' : 'Karten'} mit Einkaufspreis.',
                      '$bought of ${cards == 1 ? '1 card' : '$cards cards'} with a purchase price.',
                    ),
                    children: [
                      GroupRow(title: tr('Bezahlt', 'Paid'), value: formatEuro(paid)),
                      GroupRow(title: tr('Wert heute', 'Value today'), value: formatEuro(worth)),
                      GroupRow(
                        key: const ValueKey('wert-gewinn'),
                        title: gain < 0 ? tr('Verlust', 'Loss') : tr('Gewinn', 'Gain'),
                        chevron: false,
                        trailing: Text(
                          [formatGain(gain), if (paid > 0) '(${signed(gain, formatPercent(gain / paid))})'].join(' '),
                          style: theme.textTheme.titleSmall?.copyWith(color: gainColor(context, gain)),
                        ),
                      ),
                    ],
                  ),
                  Group(
                    title: tr('Je Karte', 'Per card'),
                    children: _preview(tr('Gewinn und Verlust je Karte', 'Gain and loss per card'), () => _holdings, _holdingRow),
                  ),
                ],
              ],
            ),
    );
  }

  String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

  /// Die Zeile unter dem Wert: was sich im Zeitraum getan hat.
  _Line _changeLine(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    if (_points.length < 2) {
      return _Line(tr('Der Verlauf beginnt heute.', 'The history starts today.'), s.onSurfaceVariant);
    }
    final first = _points.first, diff = _points.last.value - first.value;
    return _Line(
      [
        formatGain(diff),
        if (first.value > 0) '(${signed(diff, formatPercent(diff / first.value))})',
        tr('seit ${formatDate(first.day)}', 'since ${formatDate(first.day)}'),
      ].join(' '),
      gainColor(context, diff),
    );
  }
}

class _Line {
  const _Line(this.text, this.color);

  final String text;
  final Color color;
}

/// Kopf der Seite: der Wert groß wie in der Bibliothek, darunter eine Zeile.
class _Head extends StatelessWidget {
  const _Head({required this.label, required this.value, required this.line, this.cards});

  final String label;
  final double value;
  final _Line line;

  /// Zahl der Karten rechts neben dem Wert.
  final String? cards;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(formatEuro(value), key: const ValueKey('wert-betrag'), style: theme.textTheme.displaySmall),
              ),
            ),
            if (cards != null)
              Padding(
                padding: const EdgeInsets.only(left: Space.m, bottom: 6),
                child: Text(cards!, style: theme.textTheme.bodyMedium),
              ),
          ],
        ),
        Text(
          line.text,
          key: const ValueKey('wert-aenderung'), // l10n-ok
          style: theme.textTheme.bodyMedium?.copyWith(color: line.color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Hinweis in einer Gruppe, solange es dort noch nichts zu zeigen gibt.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
      child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// Eine Karte mit ihrem Gewinn oder Verlust: Bild, Name, darunter Preis
/// damals und heute, rechts der Betrag und der Anteil in Farbe.
class ValueRow extends StatelessWidget {
  const ValueRow({
    super.key,
    required this.card,
    required this.detail,
    required this.amount,
    this.share,
    this.onTap,
  });

  final CardCandidate card;
  final String detail;
  final double amount;
  final double? share;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = gainColor(context, amount);
    final percent = share == null ? null : signed(amount, formatPercent(share!));
    return Semantics(
      label: [card.displayName, formatGain(amount), ?percent].join(', '),
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
          child: Row(
            children: [
              CardImage(url: card.imageUrl, width: 40),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(card.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: Space.m),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatGain(amount), style: theme.textTheme.titleSmall?.copyWith(color: color)),
                  if (percent != null) Text(percent, style: theme.textTheme.bodySmall?.copyWith(color: color)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Alle Zeilen einer Liste der Seite „Wert“, wenn dort nur die ersten stehen.
class _AllRowsScreen extends StatelessWidget {
  const _AllRowsScreen({required this.title, required this.changes, required this.rows});

  final String title;

  /// Die Bibliothek: Ändert sie sich, entsteht die Liste neu.
  final Listenable changes;
  final List<Widget> Function() rows;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListenableBuilder(
        listenable: changes,
        builder: (context, _) {
          final list = rows();
          return ListView.separated(
            padding: const EdgeInsets.only(bottom: Space.xl),
            itemCount: list.length,
            separatorBuilder: (_, _) => Divider(height: 1, indent: Space.l, color: s.outlineVariant),
            itemBuilder: (_, i) => list[i],
          );
        },
      ),
    );
  }
}
