import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../library/value_history.dart';
import '../scan/scan_session.dart';
import '../trade/trade_search_screen.dart';
import '../trade/trade_store.dart';
import 'alert_service.dart';
import 'alert_sheet.dart';
import 'price_alerts.dart';

/// Die Seite „Preisalarme“: oben, was seinen Wunschpreis erreicht hat,
/// darunter, was noch wartet. Man erreicht sie über die Glocke im Handel;
/// einen Alarm stellt man hier über die Suche oder in der Bibliothek an der
/// Karte selbst.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({
    super.key,
    required this.alerts,
    required this.cardmarket,
    this.device,
    this.search,
    this.store,
    this.session,
    this.history,
  });

  final PriceAlerts alerts;
  final CardmarketNavigator cardmarket;
  final AlertDevice? device;

  /// Für die Suche nach einer Karte, die einen Alarm bekommen soll.
  final CardSearch? search;
  final TradeStore? store;

  /// Bibliothek, für „besitzt n“ in der Suche.
  final ScanSession? session;

  /// Für den Preisverlauf im Blatt eines Alarms.
  final ValueHistory? history;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> with WidgetsBindingObserver {
  /// Darf die App Mitteilungen zeigen? Null, solange das Gerät nicht
  /// geantwortet hat (dann steht kein Hinweis da).
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readAllowed();
    // Wer die Seite öffnet, hat die erreichten Alarme gesehen.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.alerts.markSeen());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Zurück aus den Einstellungen des Geräts: Die Erlaubnis kann neu sein.
    if (state == AppLifecycleState.resumed) _readAllowed();
  }

  Future<void> _readAllowed() async {
    final allowed = await widget.device?.allowed();
    if (mounted && allowed != _allowed) setState(() => _allowed = allowed);
  }

  Future<void> _open(PriceAlert a) async {
    await showAlertSheet(
      context,
      alerts: widget.alerts,
      card: a.card,
      foil: a.foil,
      device: widget.device,
      cardmarket: widget.cardmarket,
      history: widget.history,
    );
    if (mounted) widget.alerts.markSeen();
  }

  Future<void> _add() async {
    final search = widget.search;
    final store = widget.store;
    if (search == null || store == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => TradeSearchScreen(
        store: store,
        search: search,
        cardmarket: widget.cardmarket,
        purchase: true,
        session: widget.session,
        pick: CardPick(
          hint: tr('Karte für den Alarm, deutsch oder englisch', 'Card for the alert, German or English'),
          label: tr('Preisalarm stellen', 'Set price alert'),
          icon: Icons.notification_add_outlined,
          note: (card) => switch (widget.alerts.forCard(card)) {
            final a? => tr('Alarm ${alertLabel(a)}', 'Alert ${alertLabel(a)}'),
            null => null,
          },
          onPick: (context, card) => showAlertSheet(
            context,
            alerts: widget.alerts,
            card: card,
            chooseFoil: true,
            device: widget.device,
            history: widget.history,
          ),
        ),
      ),
    ));
    _readAllowed();
  }

  Future<void> _allow() async {
    final device = widget.device;
    if (device == null) return;
    // Solange das System noch fragen darf, fragt es selbst; danach führt nur
    // der Weg über die Einstellungen des Geräts.
    if (!await device.ask()) await device.openSystemSettings();
    await _readAllowed();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return ListenableBuilder(
      listenable: widget.alerts,
      builder: (context, _) {
        final reached = widget.alerts.reached;
        final waiting = widget.alerts.waiting;
        final empty = reached.isEmpty && waiting.isEmpty;
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('Preisalarme', 'Price alerts')),
            actions: [
              if (widget.search != null && widget.store != null)
                IconButton(
                  key: const ValueKey('alarm-neu'), // l10n-ok
                  tooltip: tr('Alarm für eine Karte stellen', 'Set an alert for a card'),
                  icon: const Icon(Icons.add),
                  onPressed: _add,
                ),
            ],
          ),
          body: empty
              ? EmptyState(
                  tr(
                    'Noch kein Preisalarm. Lege für eine Karte einen Wunschpreis fest, und Deckfux meldet sich, '
                        'sobald Cardmarket ihn erreicht.',
                    'No price alerts yet. Set a target price for a card and Deckfux lets you know once Cardmarket '
                        'reaches it.',
                  ),
                  action: widget.search != null && widget.store != null ? tr('Karte suchen', 'Search card') : null,
                  onAction: _add,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.l),
                  children: [
                    if (reached.isNotEmpty)
                      Group(
                        title: tr('Erreicht', 'Reached'),
                        children: [for (final a in reached) _tile(context, a)],
                      ),
                    if (waiting.isNotEmpty)
                      Group(
                        title: tr('Wartet', 'Waiting'),
                        children: [for (final a in waiting) _tile(context, a)],
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.l),
                      child: Text(
                        _allowed == false
                            ? tr(
                                'Cardmarket liefert die Preise einmal am Tag. Mitteilungen sind für Deckfux aus: '
                                    'Erreichte Alarme siehst du, wenn du die App öffnest.',
                                'Cardmarket updates prices once a day. Notifications are off for Deckfux: you see '
                                    'reached alerts when you open the app.',
                              )
                            : tr(
                                'Cardmarket liefert die Preise einmal am Tag. Ist die App zu, prüft das Handy im '
                                    'Hintergrund, sobald es das zulässt, und schickt eine Mitteilung. Sonst meldet '
                                    'sich Deckfux beim nächsten Öffnen.',
                                'Cardmarket updates prices once a day. While the app is closed, the phone checks '
                                    'in the background whenever it allows it and sends a notification. Otherwise '
                                    'Deckfux tells you the next time you open it.',
                              ),
                        style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
                      ),
                    ),
                    if (_allowed == false)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: Space.xs),
                          child: TextButton(
                            key: const ValueKey('alarm-mitteilungen'), // l10n-ok
                            onPressed: _allow,
                            child: Text(tr('Mitteilungen erlauben', 'Allow notifications')),
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }

  Widget _tile(BuildContext context, PriceAlert a) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final card = a.card;
    final now = widget.alerts.priceOf(a);
    final version = [
      if (card.setCode != null) card.setCode! else card.setName,
      if (a.foil) 'Foil',
    ].where((t) => t.isNotEmpty).join(' · ');
    return InkWell(
      key: ValueKey('alarm-${a.id}'),
      onTap: () => _open(a),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
        child: Row(
          children: [
            CardImage(url: card.imageUrl, width: 40),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(card.displayName, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  if (version.isNotEmpty)
                    Text(version, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: a.reached
                  ? [
                      Text(formatEuro(a.reachedPrice),
                          style: theme.textTheme.titleMedium?.copyWith(color: s.primary, fontWeight: FontWeight.w600)),
                      // Ein Wort wie in Mitteilung, Blatt und leerer Liste. Auf
                      // schmalen Handys bricht es um, statt dem Namen links
                      // den Platz zu nehmen (wie der Wert einer GroupRow).
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                        child: Text(
                          tr('Wunschpreis ${a.above ? 'ab' : 'bis'} ${formatEuro(a.target)}',
                              'Target ${formatEuro(a.target)} or ${a.above ? 'more' : 'less'}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ]
                  : [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Der Pfeil zeigt, wohin der Preis gehen muss.
                          Icon(a.above ? Icons.north_east : Icons.south_east, size: 16, color: s.onSurfaceVariant),
                          const SizedBox(width: Space.xs),
                          Text(formatEuro(a.target), style: theme.textTheme.titleMedium),
                        ],
                      ),
                      Text(tr('heute ${formatEuro(now)}', 'today ${formatEuro(now)}'), style: theme.textTheme.bodySmall),
                    ],
            ),
            const SizedBox(width: Space.xs),
            Icon(Icons.chevron_right, size: 20, color: s.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
