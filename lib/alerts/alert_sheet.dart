import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../library/price_history.dart';
import '../library/value_history.dart';
import '../scan/frame_reading.dart';
import '../trade/deck_search_screen.dart';
import 'alert_service.dart';
import 'price_alerts.dart';

/// Kurz, worauf ein Alarm wartet: „ab 5,00 €“, „bis 2,00 €“ oder „erreicht“.
String alertLabel(PriceAlert a) => a.reached
    ? tr('erreicht', 'reached')
    : a.above
        ? tr('ab ${formatEuro(a.target)}', '${formatEuro(a.target)} or more')
        : tr('bis ${formatEuro(a.target)}', '${formatEuro(a.target)} or less');

/// Öffnet das Blatt „Preisalarm“ zu einer Karte: Wunschpreis eingeben,
/// ändern oder den Alarm löschen. Gibt true zurück, wenn danach ein Alarm
/// gestellt ist.
///
/// [foil] ist das Exemplar aus der Bibliothek; mit [chooseFoil] (Suche)
/// wählt man es bei Magic im Blatt. Beim ersten gestellten Alarm fragt das
/// Gerät über [device], ob Deckfux Mitteilungen schicken darf. Mit [history]
/// steht unter dem Preis von heute sein Verlauf, sobald es einen gibt.
Future<bool> showAlertSheet(
  BuildContext context, {
  required PriceAlerts alerts,
  required CardCandidate card,
  bool foil = false,
  bool chooseFoil = false,
  AlertDevice? device,
  CardmarketNavigator? cardmarket,
  ValueHistory? history,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _AlertSheet(
      alerts: alerts,
      card: card,
      foil: foil,
      chooseFoil: chooseFoil,
      device: device,
      cardmarket: cardmarket,
      history: history,
    ),
  );
  return saved ?? false;
}

class _AlertSheet extends StatefulWidget {
  const _AlertSheet({
    required this.alerts,
    required this.card,
    required this.foil,
    required this.chooseFoil,
    this.device,
    this.cardmarket,
    this.history,
  });

  final PriceAlerts alerts;
  final CardCandidate card;
  final bool foil;
  final bool chooseFoil;
  final AlertDevice? device;
  final CardmarketNavigator? cardmarket;
  final ValueHistory? history;

  @override
  State<_AlertSheet> createState() => _AlertSheetState();
}

class _AlertSheetState extends State<_AlertSheet> {
  late bool _foil = widget.foil;
  late PriceAlert? _existing = widget.alerts.forCard(widget.card, foil: _foil);
  late final TextEditingController _target = TextEditingController(text: _startText(_existing));

  /// Ein wartender Alarm zeigt seinen Wunschpreis zum Ändern. Ein erreichter
  /// beginnt leer: Sein alter Wunschpreis ist erledigt, es braucht einen neuen.
  static String _startText(PriceAlert? a) => a == null || a.reached ? '' : formatNumber(a.target);

  @override
  void initState() {
    super.initState();
    // Wer den erreichten Alarm hier sieht, etwa aus dem Kartenblatt, hat ihn
    // gesehen wie auf der Seite „Preisalarme“: Der Punkt an Handel und
    // Glocke geht. Erst nach dem Bild, die Zähler bauen sich dabei neu.
    final alerts = widget.alerts;
    final shown = _existing;
    if (shown != null && shown.reached && !shown.seen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => alerts.markSeen(only: shown));
    }
  }

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  CardCandidate get _card => widget.card;

  double? get _now => widget.alerts.priceNow(_card.game, _card.cardmarketId!, foil: _foil);

  void _setFoil(bool value) => setState(() {
        _foil = value;
        _existing = widget.alerts.forCard(_card, foil: value);
        if (_existing != null) _target.text = _startText(_existing);
      });

  Future<void> _save(double target, double now) async {
    final alerts = widget.alerts;
    final device = widget.device;
    alerts.put(_card, foil: _foil, target: target, current: now);
    // Erst jetzt, mit dem ersten Alarm, fragt das Gerät nach Mitteilungen,
    // und nur dieses eine Mal. Wer ablehnt, sieht erreichte Alarme in der App.
    if (device != null && !alerts.askedForNotifications) {
      alerts.askedForNotifications = true;
      if (!await device.allowed()) await device.ask();
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final existing = _existing;
    final now = _now;
    final target = parseNumber(_target.text);
    final valid = target != null && target > 0 && now != null && (target - now).abs() >= 0.005;
    // Ein unveränderter Alarm hat nichts zu speichern.
    final changed =
        existing == null || existing.reached || target == null || (target - existing.target).abs() >= 0.005;
    final hint = now == null
        ? tr(
            'Für diese Karte führt Cardmarket gerade keinen Preis. Ein Alarm lässt sich stellen, sobald es einen gibt.',
            'Cardmarket has no price for this card right now. You can set an alert once there is one.',
          )
        : target == null || target <= 0
            ? tr(
                'Deckfux meldet sich, sobald der Preis bei Cardmarket deinen Wunschpreis erreicht.',
                'Deckfux lets you know as soon as the Cardmarket price reaches your target.',
              )
            : !valid
                ? tr(
                    'Der Preis liegt schon bei ${formatEuro(now)}. Wähle einen höheren oder niedrigeren Wunschpreis.',
                    'The price is already at ${formatEuro(now)}. Choose a higher or lower target.',
                  )
                : target > now
                    ? tr(
                        'Deckfux meldet sich, sobald der Preis auf ${formatEuro(target)} oder mehr steigt.',
                        'Deckfux lets you know once the price rises to ${formatEuro(target)} or more.',
                      )
                    : tr(
                        'Deckfux meldet sich, sobald der Preis auf ${formatEuro(target)} oder weniger fällt.',
                        'Deckfux lets you know once the price drops to ${formatEuro(target)} or less.',
                      );
    return SheetBody(
      title: tr('Preisalarm', 'Price alert'),
      children: [
        CardPriceHead(card: _card, foil: _foil, price: now),
        const SizedBox(height: Space.l),
        if (widget.history case final history?)
          PriceTrend(history: history, idProduct: _card.cardmarketId!, foil: _foil, today: now, compact: true),
        if (existing != null && existing.reached)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.l),
            child: Material(
              key: const ValueKey('alarm-erreicht'), // l10n-ok
              color: s.primaryContainer,
              shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: Row(
                  children: [
                    Icon(Icons.notifications_active_outlined, color: s.onPrimaryContainer),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Text(
                        tr(
                          'Erreicht am ${formatDate(existing.reachedAt!)} mit ${formatEuro(existing.reachedPrice)}. '
                              'Der Wunschpreis war ${alertLabel(_waiting(existing))}.',
                          'Reached on ${formatDate(existing.reachedAt!)} at ${formatEuro(existing.reachedPrice)}. '
                              'The target was ${alertLabel(_waiting(existing))}.',
                        ),
                        style: theme.textTheme.bodyMedium?.copyWith(color: s.onPrimaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Group(
          footer: hint,
          children: [
            GroupField(
              key: const ValueKey('alarm-wunschpreis'), // l10n-ok
              label: existing != null && existing.reached
                  ? tr('Neuer Wunschpreis', 'New target price')
                  : tr('Wunschpreis', 'Target price'),
              controller: _target,
              number: true,
              prefix: appLanguage == AppLanguage.en ? '€' : null,
              suffix: appLanguage == AppLanguage.en ? null : '€',
              hint: formatNumber(0),
              onChanged: (_) => setState(() {}),
            ),
            if (widget.chooseFoil && _card.game == Game.magic)
              GroupSwitch(title: 'Foil', value: _foil, onChanged: _setFoil),
          ],
        ),
        FilledButton(
          key: const ValueKey('alarm-stellen'), // l10n-ok
          onPressed: valid && changed ? () => _save(target, now) : null,
          child: Text(existing == null
              ? tr('Alarm stellen', 'Set alert')
              : existing.reached
                  ? tr('Alarm neu stellen', 'Set alert again')
                  : tr('Alarm ändern', 'Update alert')),
        ),
        // Wie in den übrigen Blättern: Befehle als grüne Zeilen, Löschen als
        // rote Zeile am Ende, nicht als Knopf gleich unter dem Hauptknopf.
        if (existing != null) ...[
          const SizedBox(height: Space.xl),
          Group(
            children: [
              if (widget.cardmarket != null)
                GroupRow(
                  title: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
                  action: true,
                  onTap: () => showOnCardmarket(
                    context,
                    widget.cardmarket!,
                    CardmarketUrls.product(_card.game, _card.cardmarketId!),
                  ),
                ),
              GroupRow(
                key: const ValueKey('alarm-loeschen'), // l10n-ok
                title: tr('Alarm löschen', 'Delete alert'),
                destructive: true,
                onTap: () {
                  widget.alerts.remove(existing);
                  Navigator.pop(context, false);
                },
              ),
            ],
          ),
        ] else
          const SizedBox(height: Space.l),
      ],
    );
  }

  /// Derselbe Alarm, wie er vor dem Erreichen hieß („ab 5,00 €“).
  static PriceAlert _waiting(PriceAlert a) => PriceAlert(
        id: a.id,
        card: a.card,
        foil: a.foil,
        target: a.target,
        above: a.above,
        createdAt: a.createdAt,
      );
}
