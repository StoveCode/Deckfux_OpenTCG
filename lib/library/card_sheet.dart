import 'package:flutter/material.dart';

import '../alerts/alert_service.dart';
import '../alerts/alert_sheet.dart';
import '../alerts/price_alerts.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';
import 'card_text_view.dart';
import 'folder_sheet.dart';
import 'library_filter.dart';
import 'library_screen.dart' show chooseVersion;
import 'price_history.dart';
import 'price_version_sheet.dart';
import 'proxy_dialogs.dart';
import 'rarity_picker.dart';
import 'value_history.dart';
import 'value_screen.dart' show gainColor;

/// Fragt, bevor [cards] Karten die Bibliothek verlassen. Überall dieselbe
/// Rückfrage, im Kartenblatt wie in der Mehrfachauswahl: Entfernte Karten
/// bringt nur eine Sicherung zurück. [planned]: Davon ist etwas zum Verkauf
/// vorgemerkt und hat danach kein Exemplar mehr; die Rückfrage sagt, dass
/// der Handel folgt ([TradeStore.trimPlanned]).
Future<bool> confirmRemoval(BuildContext context, int cards, {bool planned = false}) async {
  final many = cards != 1;
  final count = tr('$cards ${many ? 'Karten' : 'Karte'}', many ? '$cards cards' : '1 card');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('$count entfernen?', 'Remove $count?')),
      content: Text([
        tr(
          '${many ? 'Sie verschwinden' : 'Sie verschwindet'} aus der Bibliothek. '
              'Das lässt sich nur mit einer Sicherung rückgängig machen.',
          '${many ? 'They are' : 'It is'} removed from the library. Only a backup can undo this.',
        ),
        if (planned) tr('Die Vormerkung im Handel geht mit.', 'The planned sale in Trade goes with it.'),
      ].join(' ')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Abbrechen', 'Cancel'))),
        FilledButton(
          key: const ValueKey('entfernen-bestaetigen'), // l10n-ok
          style: destructiveButton(context),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Entfernen', 'Remove')),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Das Blatt einer Karte der Bibliothek: oben Bild und Kartentext, darunter
/// jedes Exemplar mit Stückzahl, Druck, Seltenheit, Ordner, Zustand, Sprache,
/// Proxy und Einkaufspreis.
///
/// Die Bibliothek öffnet es, und seit 1.27.0 auch das Deck für die Exemplare,
/// die in ihm stecken: Was man dort an einer Karte einstellt, ist dasselbe
/// Exemplar der Bibliothek, beide Seiten zeigen also immer dasselbe (Stove,
/// 17.12.2026: „wichtig ist, dass es dann mit der Bibliothek gesynct ist“).
mixin LibraryCardSheet<T extends StatefulWidget> on State<T> {
  ScanSession get cardLibrary;
  TradeStore get cardTrade;
  CardLookup get cardLookup;
  CardmarketNavigator get cardMarket;

  /// Der Wertverlauf. Mit ihm hat jedes Exemplar die Zeile „Preisverlauf“.
  ValueHistory? get cardHistory => null;

  /// Die Preisalarme. Mit ihnen hat jedes Exemplar die Zeile „Preisalarm“.
  PriceAlerts? get cardAlerts => null;
  AlertDevice? get cardAlertDevice => null;

  /// Zeigt, dass eine Suche läuft; null heißt fertig.
  void cardBusy(String? text);

  void cardToast(String text);

  /// Zeigt eine Seite von Cardmarket. Wer über der Startseite liegt (das
  /// Deck), schließt dafür erst seine Seiten.
  void cardOpenMarket(Uri url) => cardMarket.open(url);

  static String cardKey(SessionEntry e) => '${e.card.game.name}|${normName(e.card.name)}';

  /// Beschriftung einer Version: bei Yu-Gi-Oh die Seltenheit mit Druckcode,
  /// bei Magic Set und Nummer.
  static String versionLabel(SessionEntry e) {
    final c = e.shown;
    // Yu-Gi-Oh: Der Druck unterscheidet die Versionen, eine Seltenheit
    // zeigt die App dort nicht.
    if (c.game == Game.yugioh) return [c.setCode, c.setName].whereType<String>().join(' · ');
    return [
      [c.setCode, c.collectorNumber].whereType<String>().join(' '),
      if (c.shownVariant != null) c.shownVariant!,
    ].where((x) => x.isNotEmpty).join(' · ');
  }

  /// Wie viele Versionen der Karte [es] sind. Exemplare desselben Drucks in
  /// anderem Ordner, Zustand oder als Proxy sind keine eigene Version, eine
  /// andere Seltenheit desselben Drucks schon. Bei Yu-Gi-Oh ohne Seltenheit
  /// auch ein anderes Cardmarket-Produkt: Die Zeilen nennen es.
  static int versionCount(List<SessionEntry> es) => {
        for (final e in es) '${versionLabel(e)}|${e.rarity ?? (e.card.game == Game.yugioh ? '${e.card.cardmarketId}' : '')}',
      }.length;

  late final CardTexts cardTexts = CardTexts(cardLookup.db, cardLookup.api);

  Future<void> openLibraryCard(SessionEntry like, {SessionEntry? open}) async {
    final key = cardKey(like);
    final expanded = <SessionEntry>{?open};
    final prices = <SessionEntry, TextEditingController>{};
    // Mit Stückzahl: „1× Red Rockket“ neben „2 Karten“ sagt, wie viele der
    // Exemplare das Deck braucht.
    final inDecks = cardTrade.inDecksLine(like.card.game, like.card.name);
    // Was das Blatt schließt und danach geschehen soll.
    final picked = await showModalBottomSheet<(String, SessionEntry)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => ListenableBuilder(
          listenable: cardLibrary,
          builder: (context, _) {
            final entries = [for (final e in cardLibrary.entries) if (cardKey(e) == key) e];
            if (entries.isEmpty) {
              // Das letzte Exemplar ist entfernt: Das Blatt schließt sich.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) Navigator.maybePop(context);
              });
              return const SizedBox.shrink();
            }
            final theme = Theme.of(context);
            final s = theme.colorScheme;
            final first = entries.first.shown;
            final magic = first.game == Game.magic;
            final qty = entries.fold<int>(0, (n, e) => n + e.quantity);
            // Wie in der Liste: Drucke heißen sie bei Yu-Gi-Oh, solange jede
            // Version ihren eigenen Druckcode hat.
            final versions = versionCount(entries);
            final prints = !magic && {for (final e in entries) versionLabelOf(e.shown)}.length == versions;
            // Was davon im Handel zum Verkauf vorgemerkt ist. Hier gelesen
            // und nicht einmal vor dem Blatt: Wer Exemplare entfernt, nimmt
            // ihre Vormerkung mit, die Zeile folgt.
            final planned = cardTrade.plannedForSale(like.card.game, like.card.name);
            final indent = Space.l;

            Widget editor(SessionEntry e) {
              void save() {
                final target = cardLibrary.update(e);
                // Ging der Eintrag in einem anderen auf (Zustand, Sprache oder
                // Foil wie dort), bleibt jener offen, wie bei Ordner und Proxy.
                if (!identical(target, e)) {
                  expanded
                    ..remove(e)
                    ..add(target);
                }
                setLocal(() {});
              }

              final price = prices.putIfAbsent(
                e,
                () => TextEditingController(text: e.buyPrice == null ? '' : formatNumber(e.buyPrice!)),
              );
              final rows = <Widget>[
                GroupStepper(
                  label: tr('Stückzahl', 'Quantity'),
                  value: e.quantity,
                  onChanged: (v) {
                    final fewer = v < e.quantity;
                    cardLibrary.setQuantity(e, v);
                    // Was es nicht mehr gibt, steht nicht weiter zum Verkauf.
                    if (fewer) cardTrade.trimPlanned(e.card);
                  },
                ),
                GroupRow(
                  title: magic ? 'Version' : tr('Druck', 'Print'),
                  value: magic
                      ? [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' ')
                      : e.shown.setCode ?? e.shown.setName,
                  subtitle: e.versionOpen ? tr('Ungeprüft', 'Unverified') : null,
                  subtitleColor: e.versionOpen ? s.tertiary : null,
                  onTap: () => Navigator.pop(context, ('version', e)),
                ),
                // Yu-Gi-Oh: Seltenheit von Hand, oben die des Sets. Bei
                // mehreren Exemplaren fragt das Blatt, für wie viele sie
                // gilt: So trägt derselbe Druck verschiedene Seltenheiten.
                if (!magic)
                  GroupRow(
                    key: ValueKey('seltenheit-zeile-${e.id ?? identityHashCode(e)}'),
                    title: tr('Seltenheit', 'Rarity'),
                    value: e.rarity ?? tr('Keine Angabe', 'Not specified'),
                    onTap: () async {
                      final pick =
                          await pickRarityFor(context, card: e.card, texts: cardTexts, current: e.rarity, copies: e.quantity);
                      if (pick == null) return;
                      final (r, count) = pick;
                      final target = cardLibrary.setRarity(e, r.isEmpty ? null : r, count: count);
                      // Liegen die Exemplare danach in einem anderen
                      // Eintrag, ist jener offen.
                      if (!identical(target, e)) {
                        if (!cardLibrary.entries.contains(e)) expanded.remove(e);
                        expanded.add(target);
                      }
                      setLocal(() {});
                    },
                  ),
                // Yu-Gi-Oh: Führt Cardmarket die Karte im Set mehrfach (je
                // Seltenheit ein Produkt), steht hier, welche Version gilt.
                if (!magic) ?_priceVersionRow(context, e),
                GroupRow(
                  key: ValueKey('ordner-zeile-${e.id ?? identityHashCode(e)}'),
                  title: tr('Ordner', 'Folder'),
                  value: cardLibrary.folderName(e) ?? tr('Ohne Ordner', 'No folder'),
                  onTap: () async {
                    final pick = await pickFolder(
                      context,
                      library: cardLibrary,
                      current: e.folderId ?? LibraryFilter.noFolder,
                      copies: e.quantity,
                    );
                    if (pick == null) return;
                    final target = cardLibrary.moveCopies(e, pick.target, pick.count ?? e.quantity);
                    // Ging der Eintrag in einem anderen auf, bleibt jener offen.
                    if (!cardLibrary.entries.contains(e)) {
                      expanded
                        ..remove(e)
                        ..add(target);
                    }
                    setLocal(() {});
                  },
                ),
                GroupMenu<String>(
                  label: tr('Zustand', 'Condition'),
                  value: e.condition,
                  items: [for (final c in cardConditions) (c, c)],
                  onChanged: (v) {
                    e.condition = v;
                    save();
                  },
                ),
                GroupMenu<String>(
                  label: tr('Sprache', 'Language'),
                  value: cardLanguages.contains(e.language) ? e.language : 'EN',
                  items: [for (final c in cardLanguages) (c, c)],
                  onChanged: (v) {
                    e.language = v;
                    // Yu-Gi-Oh: Der Druckcode folgt der Sprache (DE oder EN).
                    cardLibrary.matchCodeToLanguage(e);
                    save();
                  },
                ),
                if (magic)
                  GroupSwitch(
                    title: 'Foil',
                    subtitle: e.card.foilOnly
                        ? tr('Diese Version gibt es nur als Foil', 'This version only exists in foil')
                        : e.card.price?.foilValue == null
                            ? null
                            : tr('Wert als Foil ${formatEuro(e.card.price?.foilValue)}', 'Foil value ${formatEuro(e.card.price?.foilValue)}'),
                    value: e.isFoil,
                    // Ein Druck, den es nur als Foil gibt, lässt keine Wahl.
                    onChanged: e.card.foilOnly
                        ? null
                        : (v) {
                            e.foil = v;
                            save();
                          },
                  ),
                // Proxy statt echter Karte: nicht verkaufbar, ohne Wert.
                GroupSwitch(
                  key: ValueKey('proxy-${e.id ?? identityHashCode(e)}'),
                  title: 'Proxy',
                  subtitle: tr('Nicht verkaufbar, zählt nicht zum Wert', 'Not for sale, not counted in the value'),
                  value: e.proxy,
                  onChanged: (on) async {
                    final count = on && e.quantity > 1 ? await askProxyCount(context, e.quantity) : null;
                    if (on && e.quantity > 1 && count == null) return;
                    // Die Vormerkung im Handel folgt erst, wenn das Blatt
                    // schließt (siehe unten), nicht schon hier.
                    final target = cardLibrary.markProxy(e, on, count: count);
                    // Liegen die Exemplare danach in einem anderen Eintrag,
                    // ist jener offen.
                    if (!identical(target, e)) {
                      expanded
                        ..remove(e)
                        ..add(target);
                    }
                    setLocal(() {});
                  },
                ),
                GroupField(
                  label: tr('Einkaufspreis', 'Purchase price'),
                  controller: price,
                  number: true,
                  // Euro steht im Englischen vor dem Betrag, im Deutschen dahinter.
                  prefix: appLanguage == AppLanguage.en ? '€' : null,
                  suffix: appLanguage == AppLanguage.en ? null : '€',
                  hint: formatNumber(0),
                  // Was ein Exemplar seit dem Kauf gewonnen oder verloren hat.
                  // Bei mehreren sagt die Zeile, dass sie für eines gilt:
                  // Die Seite „Wert“ nennt zum selben Eintrag den Gewinn
                  // aller Exemplare. Ohne Preis sagt sie es vorab, sonst
                  // stünde der Preis aller Exemplare für jedes da.
                  subtitle: switch ((e.buyPrice, e.proxy ? null : e.unitValue)) {
                    (final paid?, final now?) => [
                        if (e.quantity > 1)
                          now < paid ? tr('Verlust pro Stück', 'Loss per copy') : tr('Gewinn pro Stück', 'Gain per copy')
                        else
                          now < paid ? tr('Verlust', 'Loss') : tr('Gewinn', 'Gain'),
                        formatEuro((now - paid).abs()),
                        if (paid > 0) '(${formatPercent((now - paid) / paid)})',
                      ].join(' '),
                    _ => e.quantity > 1 ? tr('pro Stück', 'per copy') : null,
                  },
                  // Grün und Rot wie im Preisverlauf darunter und auf der Seite „Wert“.
                  subtitleColor: switch ((e.buyPrice, e.proxy ? null : e.unitValue)) {
                    (final paid?, final now?) => gainColor(context, now - paid),
                    _ => null,
                  },
                  onChanged: (v) {
                    e.buyPrice = parseNumber(v);
                    cardLibrary.update(e);
                  },
                ),
                // Wie sich der Preis dieser Version bewegt hat.
                if (cardHistory case final history? when e.card.cardmarketId != null)
                  if (priceTrendLabel(history, e.card.cardmarketId!, foil: e.isFoil, today: e.unitValue) case final trend?)
                    GroupRow(
                      key: ValueKey('verlauf-zeile-${e.id ?? identityHashCode(e)}'),
                      title: tr('Preisverlauf', 'Price history'),
                      value: trend.change == null || trend.change == 0 ? trend.text : null,
                      trailing: trend.change == null || trend.change == 0
                          ? null
                          : Text(
                              trend.text,
                              style: theme.textTheme.bodyMedium?.copyWith(color: gainColor(context, trend.change!)),
                            ),
                      chevron: true,
                      onTap: () =>
                          showPriceHistory(context, history: history, card: e.shown, foil: e.isFoil, today: e.unitValue),
                    ),
                // Der Alarm gilt dieser Version (bei Magic auch Foil oder nicht).
                if (cardAlerts case final alerts? when e.card.cardmarketId != null)
                  GroupRow(
                    key: ValueKey('alarm-zeile-${e.id ?? identityHashCode(e)}'),
                    title: tr('Preisalarm', 'Price alert'),
                    value: switch (alerts.forCard(e.card, foil: e.isFoil)) {
                      final a? when gameShown(a.card.game) => alertLabel(a),
                      _ => tr('Aus', 'Off'),
                    },
                    onTap: () async {
                      await showAlertSheet(
                        context,
                        alerts: alerts,
                        card: e.shown,
                        foil: e.isFoil,
                        device: cardAlertDevice,
                        history: cardHistory,
                      );
                      setLocal(() {});
                    },
                  ),
                // Ein Proxy ist für den Verkauf gesperrt. Sind alle Exemplare
                // schon vorgemerkt, gibt es nichts mehr vorzumerken: Das sagt
                // oben „Zum Verkauf vorgemerkt“.
                if (!e.proxy && cardTrade.unplannedOf(e) > 0)
                  GroupRow(
                    title: tr('Zum Verkauf vormerken', 'Plan to sell'),
                    action: true,
                    onTap: () => Navigator.pop(context, ('offer', e)),
                  ),
                if (e.card.cardmarketId != null)
                  GroupRow(
                    title: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
                    action: true,
                    onTap: () => Navigator.pop(context, ('cardmarket', e)),
                  ),
                GroupRow(
                  title: tr('Aus der Bibliothek entfernen', 'Remove from library'),
                  destructive: true,
                  // Mit Rückfrage wie in der Mehrfachauswahl: Entfernte
                  // Karten bringt nur eine Sicherung zurück.
                  onTap: () async {
                    if (!await confirmRemoval(context, e.quantity, planned: cardTrade.plannedBeyond([e]) > 0)) return;
                    if (!cardLibrary.entries.contains(e)) return;
                    expanded.remove(e);
                    cardLibrary.remove(e);
                    cardTrade.trimPlanned(e.card);
                  },
                ),
              ];
              return ColoredBox(
                color: s.surfaceContainerHighest.withValues(alpha: 0.45),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, r) in rows.indexed) ...[
                      if (i > 0) Divider(height: 1, indent: indent, color: s.outlineVariant),
                      r,
                    ],
                  ],
                ),
              );
            }

            Widget entry(SessionEntry e) {
              final isOpen = expanded.contains(e);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GroupRow(
                    key: ValueKey('eintrag-${e.id ?? identityHashCode(e)}'),
                    title: versionLabel(e),
                    subtitle: [
                      // Ohne Seltenheit von Hand nennt die Zeile die
                      // Cardmarket-Version, sonst unterschiede sie nichts.
                      if (e.rarity != null) e.rarity! else ?_priceVersionText(e),
                      e.condition,
                      e.language,
                      if (e.isFoil) 'Foil',
                      if (e.versionOpen) tr('ungeprüft', 'unverified'),
                      ?cardLibrary.folderName(e),
                    ].join(' · '),
                    value: '${e.quantity}× · ${e.proxy ? 'Proxy' : formatEuro(e.unitValue)}',
                    trailing: AnimatedRotation(
                      turns: isOpen ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(Icons.expand_more, color: s.onSurfaceVariant),
                    ),
                    onTap: () => setLocal(() => isOpen ? expanded.remove(e) : expanded.add(e)),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: isOpen ? editor(e) : const SizedBox(width: double.infinity),
                  ),
                ],
              );
            }

            return SheetBody(
              title: tr('In der Bibliothek', 'In the library'),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CardImage(url: first.imageUrl, width: 112, label: first.displayName),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(first.displayName, style: theme.textTheme.titleLarge),
                          if (first.otherName != null)
                            Text(first.otherName!, style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
                          const SizedBox(height: Space.s),
                          Text(formatEuro(ScanSession.valueOf(entries)), style: theme.textTheme.headlineSmall),
                          Text(
                            tr(
                              '$qty ${qty == 1 ? 'Karte' : 'Karten'}'
                                  '${versions > 1 ? ' in $versions ${prints ? 'Drucken' : 'Versionen'}' : ''}',
                              '${qty == 1 ? '1 card' : '$qty cards'}'
                                  '${versions > 1 ? ' in $versions ${prints ? 'prints' : 'versions'}' : ''}',
                            ),
                            style: theme.textTheme.bodySmall,
                          ),
                          // Wo die Karte gespielt wird, steht hier von selbst.
                          if (inDecks != null)
                            Text(
                              inDecks,
                              key: const ValueKey('in-decks'),
                              style: theme.textTheme.bodySmall,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (planned > 0)
                            Text(
                              tr('Zum Verkauf vorgemerkt: $planned', 'Planned for sale: $planned'),
                              key: const ValueKey('zum-verkauf'), // l10n-ok
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.m),
                // Neu laden, wenn sich die Sprache ändert (deutscher oder englischer Text).
                CardTextView(
                  key: ValueKey('${entries.first.card.name}|${entries.first.language}'),
                  card: entries.first.card,
                  language: entries.first.language,
                  texts: cardTexts,
                ),
                Group(
                  title: magic ? tr('Versionen', 'Versions') : tr('Drucke', 'Prints'),
                  children: [for (final e in entries) entry(e)],
                ),
                Group(
                  children: [
                    GroupRow(
                      title: magic
                          ? tr('Weitere Version hinzufügen', 'Add another version')
                          : tr('Weiteren Druck hinzufügen', 'Add another print'),
                      action: true,
                      onTap: () => Navigator.pop(context, ('add', entries.first)),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    // Ein Proxy ist für den Verkauf gesperrt: Vormerkungen, denen danach das
    // echte Exemplar fehlt, gehen mit. Erst wenn das Blatt schließt, wie in
    // der Mehrfachauswahl, nicht schon beim Umschalten: Wer sich vertippt und
    // den Proxy gleich wieder ausschaltet, behält den Verkauf mit Preis,
    // Käufer und Notiz.
    cardTrade.trimPlannedOf([for (final x in cardLibrary.entries) if (cardKey(x) == key) x]);
    if (picked == null || !mounted) return;
    final (what, e) = picked;
    switch (what) {
      case 'version':
        await _switchVersion(e);
      case 'offer':
        // Mehr als da ist, lässt sich nicht vormerken.
        final free = cardTrade.unplannedOf(e);
        if (free == 0) {
          cardToast(tr('Alle Exemplare dieser Karte sind schon zum Verkauf vorgemerkt. Siehe Tab Handel.',
              'All copies of this card are already planned for sale. See the Trade tab.'));
          break;
        }
        // Mit mehreren freien Exemplaren fragt das Blatt, wie viele gemeint
        // sind, wie bei Ordner, Seltenheit und Proxy; die Mehrfachauswahl
        // merkt unter demselben Namen alle vor.
        var n = 1;
        if (free > 1) {
          final count = await askCopyCount(
            context,
            free,
            title: tr('Wie viele vormerken?', 'How many to plan?'),
            label: tr('Zum Verkauf', 'For sale'),
            confirm: tr('Vormerken', 'Plan'),
          );
          if (count == null || !mounted) break;
          n = count;
        }
        cardTrade.offer(e, quantity: n);
        final price = formatEuro(e.unitValue);
        cardToast(switch ((n, e.unitValue)) {
          // Ohne Preis gibt es keinen Vorschlag zu nennen.
          (1, null) => tr('Zum Verkauf vorgemerkt, noch ohne Preis. Siehe Tab Handel.',
              'Planned for sale, no price yet. See the Trade tab.'),
          (_, null) => tr('$n Karten zum Verkauf vorgemerkt, noch ohne Preis. Siehe Tab Handel.',
              '$n cards planned for sale, no price yet. See the Trade tab.'),
          (1, _) => tr('Vorgemerkt mit $price als Preisvorschlag. Siehe Tab Handel.',
              'Planned for sale, suggested price $price. See the Trade tab.'),
          _ => tr('$n Karten zum Verkauf vorgemerkt, Preisvorschlag $price pro Stück. Siehe Tab Handel.',
              '$n cards planned for sale, suggested price $price each. See the Trade tab.'),
        });
      case 'cardmarket':
        cardOpenMarket(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
      case 'price':
        await _choosePriceVersion(e);
      case 'add':
        await _addVersion(e);
    }
  }

  /// Cardmarket-Version eines Yu-Gi-Oh-Exemplars, wenn Cardmarket die Karte
  /// im Set in mehreren Versionen führt: ihre Stelle nach Preis und ihre
  /// Seltenheit, soweit bekannt. Sonst null.
  ({int place, int count, String? known})? _priceVersion(SessionEntry e) {
    final rarities = cardLibrary.rarities;
    final id = e.card.cardmarketId;
    if (e.card.game != Game.yugioh || rarities == null || id == null) return null;
    final versions = priceVersions(rarities, id, (p) => cardLookup.cardmarket.price(Game.yugioh, p));
    if (versions.length < 2) return null;
    return (place: versions.indexWhere((v) => v.$1 == id) + 1, count: versions.length, known: rarities.rarityOf(id));
  }

  /// Die Version in der Zeile eines Exemplars: ihre Stelle nach Preis. Liegt
  /// derselbe Druck in zwei Versionen da, sähen beide Zeilen sonst gleich aus
  /// (Stoves Perfectron Hydradrive Dragon). Nie die Seltenheit der Version:
  /// An dieser Stelle steht die Seltenheit des Exemplars, und die hat hier
  /// niemand gewählt (ohne Seltenheit gilt das günstigste Produkt). Die Zeile
  /// „Cardmarket-Version“ nennt sie unter eigener Beschriftung.
  String? _priceVersionText(SessionEntry e) {
    final v = _priceVersion(e);
    if (v == null) return null;
    return tr('Version ${v.place} von ${v.count}', 'Version ${v.place} of ${v.count}');
  }

  /// Zeile „Cardmarket-Version“ eines Yu-Gi-Oh-Exemplars, wenn Cardmarket
  /// die Karte im Set in mehreren Versionen führt: deren Seltenheit, sonst
  /// die Stelle nach Preis. Offen (bernsteinfarben) ist es, wenn das
  /// Exemplar eine Seltenheit hat, der Preis aber noch keiner Version
  /// zugeordnet ist.
  Widget? _priceVersionRow(BuildContext context, SessionEntry e) {
    final v = _priceVersion(e);
    if (v == null) return null;
    final known = v.known;
    return GroupRow(
      key: ValueKey('preisversion-zeile-${e.id ?? identityHashCode(e)}'),
      title: tr('Cardmarket-Version', 'Cardmarket version'),
      value: known ?? tr('${v.place} von ${v.count}', '${v.place} of ${v.count}'),
      subtitle: known == null && e.rarity != null
          ? tr('Preis von ${e.rarity} noch offen', 'Price of ${e.rarity} still open')
          : null,
      subtitleColor: Theme.of(context).colorScheme.tertiary,
      onTap: () => Navigator.pop(context, ('price', e)),
    );
  }

  Future<void> _choosePriceVersion(SessionEntry e) async {
    final rarities = cardLibrary.rarities;
    if (rarities == null || e.card.cardmarketId == null) return;
    final pick = await pickPriceVersion(
      context,
      entry: e,
      rarities: rarities,
      price: (p) => cardLookup.cardmarket.price(Game.yugioh, p),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case PriceVersionOpen(:final idProduct):
        cardOpenMarket(CardmarketUrls.product(Game.yugioh, idProduct));
      case PriceVersionChosen(:final idProduct):
        final now = cardLibrary.choosePriceVersion(e, idProduct);
        await openLibraryCard(now, open: now);
    }
  }

  /// Version wechseln: Die Liste enthält alle Versionen, nicht nur die, die
  /// der Scan in Frage zog. Danach öffnet die Karte wieder.
  Future<void> _switchVersion(SessionEntry e) async {
    final magic = e.card.game == Game.magic;
    cardBusy(tr('Suche alle ${magic ? 'Versionen' : 'Drucke'} …', 'Searching all ${magic ? 'versions' : 'prints'} …'));
    var searched = false;
    try {
      final all = await CardSearch(cardLookup.db, cardLookup).versions(e.card.game, e.card.name, language: e.language);
      if (all.length > e.alternatives.length) e.alternatives = all;
      searched = true;
    } catch (_) {
      // Ohne Netz bleibt die Liste des Scans.
    }
    if (!mounted) return;
    cardBusy(null);
    if (e.alternatives.length < 2) {
      // Eine übernommene Karte kann als ungeprüft gelten, ohne dass es eine
      // andere Version gibt: Dann ist nichts zu prüfen.
      if (searched && e.versionOpen && cardLibrary.entries.contains(e)) {
        e.versionOpen = false;
        cardLibrary.update(e);
      }
      return cardToast(tr('Zu dieser Karte ist keine andere Version bekannt.', 'No other version of this card is known.'));
    }
    final now = await chooseVersion(context, cardLibrary, e, openMarket: cardOpenMarket);
    if (now != null && mounted) await openLibraryCard(now, open: now);
  }

  /// Fügt zu einer Karte eine weitere Version hinzu: Die App sucht alle
  /// Versionen der Karte, der Nutzer wählt eine.
  Future<void> _addVersion(SessionEntry like) async {
    final ygo = like.card.game == Game.yugioh;
    cardBusy(tr(
          'Suche alle ${ygo ? 'Drucke' : 'Versionen'} von ${like.shown.displayName} …',
          'Searching all ${ygo ? 'prints' : 'versions'} of ${like.shown.displayName} …',
        ));
    List<CardCandidate> all;
    try {
      final search = CardSearch(cardLookup.db, cardLookup);
      if (like.card.game == Game.yugioh) {
        // Yu-Gi-Oh: englische und deutsche Drucke stehen beide zur Wahl, die
        // deutschen mit ihrem eigenen Code (MAMS-DE016). Die Sprache des
        // gewählten Drucks gilt dann für das neue Exemplar.
        final en = await search.versions(Game.yugioh, like.card.name, language: 'EN');
        final de = await search.versions(Game.yugioh, like.card.name, language: 'DE');
        final enCodes = {for (final c in en) c.setCode};
        final german = [for (final c in de) if (c.setCode != null && !enCodes.contains(c.setCode)) c];
        all = like.language == 'DE' ? [...german, ...en] : [...en, ...german];
      } else {
        all = await search.versions(Game.magic, like.card.name, language: like.language);
      }
    } catch (e) {
      if (mounted) cardBusy(null);
      cardToast(tr('Die Suche ist fehlgeschlagen. Besteht eine Internetverbindung?', 'The search failed. Are you connected to the internet?'));
      return;
    }
    if (!mounted) return;
    cardBusy(null);
    final r = ScanResult(game: like.card.game, confidence: Confidence.auswahl, candidates: all, summary: '');
    if (r.candidates.isEmpty) {
      cardToast(tr('Zu ${like.shown.displayName} sind keine Versionen bekannt.', 'No versions of ${like.shown.displayName} are known.'));
      return;
    }
    final picked = await showModalBottomSheet<CardCandidate>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: ScanResult(
          game: like.card.game,
          confidence: Confidence.auswahl,
          candidates: r.candidates,
          summary: ygo
              ? tr(
                  'Welcher Druck kommt dazu? ${r.candidates.length == 1 ? 'Ein Druck' : '${r.candidates.length} Drucke'}, '
                      'deutsche und englische. Die Seltenheit wählst du danach.',
                  'Which print do you want to add? ${r.candidates.length == 1 ? 'One print' : '${r.candidates.length} prints'}, '
                      'German and English. You choose the rarity next.',
                )
              : tr(
                  'Welche Version kommt dazu? ${r.candidates.length == 1 ? 'Eine Version' : '${r.candidates.length} Versionen'}, '
                      'die neuesten oben.',
                  'Which version do you want to add? ${r.candidates.length == 1 ? 'One version' : '${r.candidates.length} versions'}, '
                      'newest first.',
                ),
        ),
        // Nichts gescannt: kein „Gelesen“, nichts zu verwerfen.
        confirmLabel: tr('Hinzufügen', 'Add'),
        cancelLabel: tr('Abbrechen', 'Cancel'),
        onOpenCardmarket: (card) {
          Navigator.of(context).pop();
          cardOpenMarket(CardmarketUrls.product(card.game, card.cardmarketId!));
        },
        onManualSearch: null,
      ),
    );
    if (picked == null || !mounted) return;
    // Ein deutscher Yu-Gi-Oh-Druck wird ein deutsches Exemplar, ein englischer ein englisches.
    final language = picked.game == Game.yugioh ? (picked.language ?? like.language) : like.language;
    final added =
        cardLibrary.add(picked, alternatives: [for (final c in r.candidates) if (c.language == picked.language) c], language: language);
    // Zurück ins Blatt, das neue Exemplar offen: Seltenheit und Ordner
    // stellt man gleich dort ein, wie nach „Druck“ oder „Version“.
    await openLibraryCard(added, open: added);
  }

  static String versionLabelOf(CardCandidate c) => c.game == Game.yugioh
      ? c.setCode ?? c.setName
      : [c.setCode, c.collectorNumber].whereType<String>().join(' ');
}
