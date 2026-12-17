import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../library/folder_sheet.dart';
import '../library/library_filter.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'collection_share.dart';
import 'shared_store.dart';

/// „214 Karten“.
String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

/// Was sich aus einer geteilten Sammlung in die eigene Bibliothek übernehmen
/// lässt (Stove, 12.12.2026: geteilte Bibliotheken in die eigene importieren,
/// mit Sicherheitsabfrage, für gemeinsames Scannen).
///
/// Wer mitscannt, teilt seine Sammlung mehr als einmal. Darum weiß der Plan,
/// was von demselben Menschen und Teil schon übernommen wurde ([last]), und
/// nennt, was seitdem dazugekommen ist ([fresh]): So liegt keine Karte
/// doppelt in der Bibliothek.
class SharedImportPlan {
  SharedImportPlan(SharedCollection collection, this.last)
      : all = [
          for (final e in collection.entries)
            if (gameShown(e.card.game)) e,
        ],
        hidden = collection.entries
            .where((e) => !gameShown(e.card.game))
            .fold(0, (n, e) => n + e.quantity),
        hiddenGames = {
          for (final e in collection.entries)
            if (!gameShown(e.card.game)) e.card.game,
        } {
    // Je Exemplar abziehen, was schon übernommen ist; der Rest ist neu.
    final rest = Map.of(last?.counts ?? const <String, int>{});
    int known(String key, int want) {
      final have = rest[key] ?? 0;
      final n = have < want ? have : want;
      if (n > 0) rest[key] = have - n;
      return n;
    }

    // Auch die Karten abgewählter Spiele werden abgezogen: Sie stehen noch
    // in der Datei und gelten nicht als abgegeben.
    final entries = collection.entries;
    final open = [for (final e in entries) e.quantity - known(e.key, e.quantity)];
    // Erst danach, was damals ohne Produkt oder ohne Seltenheit dastand: Wer
    // gemeinsam scannt, trägt beides nach, und die Karte läge sonst zweimal
    // in der Bibliothek. In dieser Reihenfolge nimmt eine nachgetragene
    // Karte keiner unveränderten den Platz weg.
    for (final (i, e) in entries.indexed) {
      var left = open[i];
      for (final k in e.earlierKeys) {
        left -= known(k, left);
      }
      if (left > 0 && gameShown(e.card.game)) fresh.add(e.withQuantity(left));
    }
    gone = rest.values.fold(0, (a, b) => a + b);
  }

  /// Der Stand, der zuletzt übernommen wurde; null beim ersten Mal.
  final SharedImport? last;

  /// Alle Karten der Sammlung, ohne die abgewählter Spiele.
  final List<SharedEntry> all;

  /// Was seit [last] dazugekommen ist, und was sich beim Besitzer so
  /// geändert hat, dass es nicht wiederzuerkennen ist. Ohne [last] dasselbe
  /// wie [all].
  final List<SharedEntry> fresh = [];

  /// Karten aus [last], die so nicht mehr in der Datei stehen: beim Besitzer
  /// geändert (Version, Seltenheit, Zustand, Sprache) oder abgegeben. Aus
  /// der eigenen Bibliothek nimmt sie niemand heraus; das Blatt nennt nur
  /// ihre Zahl.
  late final int gone;

  /// Karten abgewählter Spiele: Sie bleiben draußen, sonst lägen sie
  /// unsichtbar in der Bibliothek.
  final int hidden;
  final Set<Game> hiddenGames;

  static int count(Iterable<SharedEntry> list) => list.fold(0, (n, e) => n + e.quantity);

  int get allCards => count(all);
  int get freshCards => count(fresh);

  /// Schon einmal übernommen, und es ist seitdem etwas dazugekommen, aber
  /// nicht alles ist neu: Dann gibt es etwas zu wählen.
  bool get hasChoice => last != null && freshCards > 0 && freshCards < allCards;

  /// Schon einmal übernommen, und nichts ist neu.
  bool get nothingNew => last != null && freshCards == 0;
}

/// Was beim Übernehmen in die Bibliothek kam: je Eintrag die Stückzahl, die
/// dazukam. Damit nimmt „Rückgängig“ genau diese Karten wieder heraus.
typedef SharedImportResult = List<(SessionEntry, int)>;

/// Legt [entries] in die Bibliothek, mit [folderId] in diesen Ordner. Gleiche
/// Karten zählt die Bibliothek zusammen. Preise kommen aus den eigenen
/// Preisdaten, nicht aus der Datei; Einkaufspreise gibt es in der Datei nicht.
SharedImportResult importShared(ScanSession library, List<SharedEntry> entries, {int? folderId}) {
  final added = <(SessionEntry, int)>[];
  library.bulk(() {
    // In der Reihenfolge der Datei: Ihr erster Eintrag steht danach oben.
    for (final e in entries.reversed) {
      final entry = library.add(
        CardCandidate.fromJson(e.card.toJson()),
        quantity: e.quantity,
        language: e.language,
        folderId: folderId,
        condition: e.condition,
        foil: e.foil,
        rarity: e.rarity,
        unverified: e.unverified,
      );
      added.add((entry, e.quantity));
    }
  });
  return added;
}

/// Nimmt wieder heraus, was [importShared] hineingelegt hat, ebenso eine
/// eingefügte Kartenliste oder eine CSV-Datei. Einträge, die es inzwischen
/// nicht mehr gibt, bleiben, wie sie sind.
void undoSharedImport(ScanSession library, SharedImportResult added) {
  library.bulk(() {
    for (final (entry, n) in added) {
      // Kamen inzwischen Preise an, hat die Bibliothek neu eingelesen:
      // Derselbe Eintrag ist dann ein neues Objekt mit derselben Nummer.
      final all = library.everything;
      final live = all.contains(entry)
          ? entry
          : all.where((e) => entry.id != null && e.id == entry.id).firstOrNull;
      if (live == null) continue;
      library.setQuantity(live, live.quantity - n);
    }
  });
}

/// Die Sicherheitsabfrage vor dem Übernehmen: was dazukommt, wohin, und ob
/// von diesem Menschen schon etwas übernommen wurde. Erst der Knopf mit der
/// Kartenzahl legt die Karten in die Bibliothek. Gibt zurück, was dazukam
/// (leer: nichts, null: abgebrochen), und meldet es unten mit „Rückgängig“.
Future<SharedImportResult?> showSharedImport(
  BuildContext context, {
  required SharedCollection collection,
  required SharedStore store,
  required ScanSession library,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final before = store.lastImport(collection);
  final plan = SharedImportPlan(collection, before);
  final choice = await showModalBottomSheet<(List<SharedEntry>, int?)>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _ImportSheet(collection: collection, plan: plan, library: library),
  );
  if (choice == null) return null;
  final (entries, folderId) = choice;
  final added = importShared(library, entries, folderId: folderId);
  // Gemerkt wird der ganze Stand: Was jetzt nicht dabei war, lag schon da.
  store.rememberImport(collection, plan.all, folderId: library.folder(folderId)?.id);
  final n = SharedImportPlan.count(entries);
  final folder = library.folder(folderId)?.name;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      // Mit „Rückgängig“ bliebe die Meldung sonst stehen, bis man sie
      // antippt, und deckte unten die Leiste ab.
      persist: false,
      content: Text(folder == null
          ? tr(
              '${_cards(n)} ${n == 1 ? 'liegt' : 'liegen'} jetzt in deiner Bibliothek.',
              '${_cards(n)} ${n == 1 ? 'is' : 'are'} now in your library.',
            )
          : tr(
              '${_cards(n)} ${n == 1 ? 'liegt' : 'liegen'} jetzt in deiner Bibliothek, im Ordner „$folder“.',
              '${_cards(n)} ${n == 1 ? 'is' : 'are'} now in your library, in the folder “$folder”.',
            )),
      action: SnackBarAction(
        label: tr('Rückgängig', 'Undo'),
        onPressed: () {
          undoSharedImport(library, added);
          store.restoreImport(collection, before);
        },
      ),
    ));
  return added;
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet({required this.collection, required this.plan, required this.library});

  final SharedCollection collection;
  final SharedImportPlan plan;
  final ScanSession library;

  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  /// Nur was neu ist, wenn es diese Wahl gibt; sonst alles.
  late bool _onlyNew = widget.plan.hasChoice;

  /// Wohin die Karten kommen: null für keinen Ordner. Vorgeschlagen wird
  /// der Ordner vom letzten Übernehmen dieser Sammlung.
  late int? _folder = widget.library.folder(widget.plan.last?.folderId)?.id;

  SharedImportPlan get _plan => widget.plan;

  Future<void> _chooseFolder() async {
    final pick = await pickFolder(context, library: widget.library, current: _folder ?? LibraryFilter.noFolder);
    if (pick == null || !mounted) return;
    setState(() => _folder = pick.target);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final c = widget.collection;
    final last = _plan.last;
    // Zwei Stände vom selben Tag sind beim gemeinsamen Scannen die Regel:
    // Ohne Uhrzeit läse sich der neue wie der schon übernommene.
    final sameDay = last != null && DateUtils.isSameDay(last.createdAt, c.createdAt);
    String stand(DateTime d) => sameDay ? formatDateTime(d) : formatDate(d);
    final entries = _onlyNew ? _plan.fresh : _plan.all;
    final n = SharedImportPlan.count(entries);
    // Ein Ordner, der inzwischen gelöscht wurde, gilt als keiner.
    final folder = widget.library.folder(_folder);
    Widget check(bool on) => on ? Icon(Icons.check, size: 20, color: s.primary) : const SizedBox(width: 20);

    return SheetBody(
      title: tr('In meine Bibliothek übernehmen', 'Add to my library'),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.l),
          child: Text(
            [
              tr('Sammlung von ${c.owner}', "${c.owner}'s collection"),
              ?c.part,
              tr('Stand ${stand(c.createdAt)}', 'As of ${stand(c.createdAt)}'),
            ].join(' · '),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        // Schon einmal übernommen: Das steht vor allem anderen.
        if (last != null)
          Padding(
            key: const ValueKey('uebernehmen-schon'), // l10n-ok
            padding: const EdgeInsets.only(bottom: Space.l),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 20, color: s.tertiary),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Text(
                    [
                      // Am Tag des Stands übernommen: Das Datum steht einmal.
                      if (formatDate(last.importedAt) == formatDate(last.createdAt))
                        tr(
                          'Von ${c.owner} hast du den Stand vom ${stand(last.createdAt)} schon übernommen '
                              '(${_cards(last.cards)}).',
                          'You already added ${c.owner}\'s collection as of ${stand(last.createdAt)} '
                              '(${_cards(last.cards)}).',
                        )
                      else
                        tr(
                          'Von ${c.owner} hast du am ${formatDate(last.importedAt)} schon den Stand vom '
                              '${stand(last.createdAt)} übernommen (${_cards(last.cards)}).',
                          'On ${formatDate(last.importedAt)} you already added ${c.owner}\'s collection as of '
                              '${stand(last.createdAt)} (${_cards(last.cards)}).',
                        ),
                      if (_plan.nothingNew)
                        tr(
                          'Seitdem ist nichts dazugekommen. Noch einmal übernehmen legt die Karten doppelt an.',
                          'Nothing has been added since. Adding it again puts the cards in twice.',
                        ),
                      if (_plan.gone > 0)
                        tr(
                          '${_cards(_plan.gone)} von damals ${_plan.gone == 1 ? 'steht' : 'stehen'} so nicht mehr in '
                              'der Datei (geändert oder abgegeben) und ${_plan.gone == 1 ? 'bleibt' : 'bleiben'} '
                              'in deiner Bibliothek.',
                          '${_cards(_plan.gone)} from last time ${_plan.gone == 1 ? 'is' : 'are'} no longer in the '
                              'file like that (changed or given away) and ${_plan.gone == 1 ? 'stays' : 'stay'} '
                              'in your library.',
                        ),
                    ].join(' '),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
        if (_plan.hasChoice)
          Group(
            children: [
              GroupRow(
                key: const ValueKey('uebernehmen-neu'), // l10n-ok
                title: tr('Nur was neu ist', 'Only what is new'),
                // Auch was der Besitzer seitdem geändert hat, kommt als neue
                // Karte: Die alte Fassung bleibt daneben liegen.
                subtitle: tr(
                  '${_cards(_plan.freshCards)}, neu oder geändert',
                  '${_cards(_plan.freshCards)}, new or changed',
                ),
                trailing: check(_onlyNew),
                onTap: () => setState(() => _onlyNew = true),
              ),
              GroupRow(
                key: const ValueKey('uebernehmen-alles'), // l10n-ok
                title: tr('Alles', 'Everything'),
                subtitle: tr(
                  '${_cards(_plan.allCards)}, was du schon übernommen hast, liegt danach doppelt da',
                  '${_cards(_plan.allCards)}; what you already added will be there twice',
                ),
                trailing: check(!_onlyNew),
                onTap: () => setState(() => _onlyNew = false),
              ),
            ],
          ),
        Group(
          footer: [
            tr(
              'Die Karten kommen zu deiner Bibliothek dazu. Was schon da ist, bleibt; gleiche Karten zählt Deckfux zusammen.',
              'The cards are added to your library. What is already there stays; Deckfux adds up identical cards.',
            ),
            // Es gibt zwei Spiele, und eins ist immer gewählt: Draußen bleibt
            // höchstens eines.
            if (_plan.hiddenGames.firstOrNull?.label case final game?)
              tr(
                '${_plan.hidden} $game-${_plan.hidden == 1 ? 'Karte bleibt' : 'Karten bleiben'} draußen: '
                    '$game ist in den Einstellungen unter „Spiele“ abgewählt.',
                '${_plan.hidden == 1 ? '1 $game card is' : '${_plan.hidden} $game cards are'} left out: '
                    '$game is turned off in Settings under “Games”.',
              ),
          ].join(' '),
          children: [
            GroupRow(
              key: const ValueKey('uebernehmen-ordner'), // l10n-ok
              title: tr('Ordner', 'Folder'),
              value: folder?.name ?? tr('Ohne Ordner', 'No folder'),
              onTap: _chooseFolder,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: Space.l),
          child: FilledButton.icon(
            key: const ValueKey('uebernehmen-los'), // l10n-ok
            onPressed: n == 0 ? null : () => Navigator.pop(context, (entries, folder?.id)),
            icon: const Icon(Icons.library_add_outlined),
            label: Text(
              n == 0
                  ? tr('Übernehmen', 'Add')
                  : _plan.nothingNew
                      ? tr('${_cards(n)} noch einmal übernehmen', 'Add ${_cards(n)} again')
                      : tr('${_cards(n)} übernehmen', 'Add ${_cards(n)}'),
            ),
          ),
        ),
      ],
    );
  }
}
