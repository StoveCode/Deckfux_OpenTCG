import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../data/ygo_rarity.dart';
import '../scan/scan_session.dart';

/// Was im Blatt „Cardmarket-Version“ gewählt wurde.
sealed class PriceVersionPick {
  const PriceVersionPick(this.idProduct);
  final int idProduct;
}

/// Das Exemplar ist diese Version.
class PriceVersionChosen extends PriceVersionPick {
  const PriceVersionChosen(super.idProduct);
}

/// Die Version auf Cardmarket ansehen: Dort steht ihre Seltenheit, und die
/// App merkt sie sich.
class PriceVersionOpen extends PriceVersionPick {
  const PriceVersionOpen(super.idProduct);
}

/// Die Versionen, nach Preis geordnet, wie sie die App beschriftet.
List<(int, PriceInfo?)> priceVersions(YgoRarity rarities, int idProduct, PriceInfo? Function(int id) price) {
  final list = [for (final id in rarities.versions(idProduct)) (id, price(id))];
  list.sort((a, b) => (a.$2?.value ?? double.infinity).compareTo(b.$2?.value ?? double.infinity));
  return list;
}

/// Blatt für ein Yu-Gi-Oh-Exemplar, dessen Karte Cardmarket im Set in
/// mehreren Versionen führt: Welche ist es? Jede Version zeigt ihren Preis
/// und, wenn bekannt, ihre Seltenheit (laut Cardmarket oder von Hand
/// zugeordnet). Der Pfeil öffnet sie auf Cardmarket.
Future<PriceVersionPick?> pickPriceVersion(
  BuildContext context, {
  required SessionEntry entry,
  required YgoRarity rarities,
  required PriceInfo? Function(int id) price,
}) {
  final id = entry.card.cardmarketId!;
  final versions = priceVersions(rarities, id, price);
  return showModalBottomSheet<PriceVersionPick>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
    builder: (context) {
      final theme = Theme.of(context);
      return SheetBody(
        title: tr('Cardmarket-Version', 'Cardmarket version'),
        children: [
          Text(
            '${entry.shown.displayName} · ${entry.card.setCode ?? entry.card.setName}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: Space.m),
          Group(
            footer: tr(
              'Cardmarket führt die Karte in diesem Set ${versions.length}-mal, je Seltenheit einmal. Welche Version '
                  'welche Seltenheit ist, steht nur auf Cardmarket: Öffnest du eine über den Pfeil, merkt sich die App '
                  'ihre Seltenheit. Wählst du eine Version ohne Seltenheit, gilt sie künftig für '
                  '${entry.rarity ?? 'die Seltenheit des Exemplars'}.',
              'Cardmarket lists this card in this set ${versions.length} times, once per rarity. Which version is '
                  'which rarity is only shown on Cardmarket: open one with the arrow and the app remembers its '
                  'rarity. If you choose a version without a rarity, it applies to '
                  '${entry.rarity ?? 'the rarity of the copy'} from now on.',
            ),
            children: [
              for (final (i, (product, p)) in versions.indexed)
                GroupRow(
                  key: ValueKey('preisversion-$product'),
                  leading: Icon(
                    product == id ? Icons.check_circle : Icons.circle_outlined,
                    size: 22,
                    color: product == id ? theme.colorScheme.primary : theme.colorScheme.outlineVariant,
                  ),
                  title:
                      rarities.rarityOf(product) ??
                      tr('Version ${i + 1} von ${versions.length}', 'Version ${i + 1} of ${versions.length}'),
                  subtitle: switch (rarities.rarityOf(product)) {
                    null => tr('Seltenheit unbekannt', 'Rarity unknown'),
                    _ when rarities.fromCardmarket(product) => tr('laut Cardmarket', 'according to Cardmarket'),
                    _ => tr('von dir zugeordnet', 'assigned by you'),
                  },
                  value: formatEuro(p?.value),
                  trailing: IconButton(
                    key: ValueKey('preisversion-cm-$product'),
                    tooltip: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
                    icon: const Icon(Icons.open_in_new, size: 20),
                    onPressed: () => Navigator.pop(context, PriceVersionOpen(product)),
                  ),
                  onTap: () => Navigator.pop(context, PriceVersionChosen(product)),
                ),
            ],
          ),
        ],
      );
    },
  );
}
