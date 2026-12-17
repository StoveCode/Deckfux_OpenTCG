import 'package:flutter/material.dart';

import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/app_db.dart';
import '../data/models.dart';
import '../library/folder_sheet.dart';
import '../trade/new_deck_screen.dart';
import '../trade/trade_store.dart';
import 'frame_reading.dart';
import 'scan_session.dart';

/// Wohin der Scan eine Karte legt. Jede gescannte Karte kommt in die
/// Bibliothek: Man hält sie in der Hand, also besitzt man sie. Ein Ordner
/// ist dort ihr Lagerort, in ein Deck wird sie zusätzlich eingetragen.
///
/// Mit „Nur scannen“ ([AppSettings.scanOnly], seit 1.28.0) kommt nichts in
/// die Bibliothek: Ein Deck als Ziel bekommt die Karte trotzdem, sonst
/// zeigt der Scan sie nur.
@immutable
class ScanTarget {
  const ScanTarget.library()
      : folderId = null,
        deckId = null,
        side = false;

  const ScanTarget.folder(int id)
      : folderId = id,
        deckId = null,
        side = false;

  /// Mit [side] ins Sideboard oder Side Deck. Sonst ins Hauptdeck; bei
  /// Yu-Gi-Oh entscheidet die Karte selbst zwischen Main und Extra Deck.
  const ScanTarget.deck(int id, {this.side = false})
      : deckId = id,
        folderId = null;

  final int? folderId;
  final int? deckId;
  final bool side;

  bool get isLibrary => folderId == null && deckId == null;

  DeckZone get zone => side ? DeckZone.side : DeckZone.main;

  /// Eintrag in `meta`, unter dem das Ziel den Neustart übersteht.
  static const String metaKey = 'scan_target';

  /// Gespeicherte Form, null für die Bibliothek.
  String? get stored => folderId != null
      ? 'folder:$folderId'
      : deckId != null
          ? 'deck:$deckId${side ? ':side' : ''}'
          : null;

  static ScanTarget parse(String? stored) {
    final parts = (stored ?? '').split(':');
    final id = parts.length > 1 ? int.tryParse(parts[1]) : null;
    if (id == null) return const ScanTarget.library();
    return switch (parts.first) {
      'folder' => ScanTarget.folder(id),
      'deck' => ScanTarget.deck(id, side: parts.length > 2 && parts[2] == 'side'),
      _ => const ScanTarget.library(),
    };
  }

  /// Dieses Ziel, solange es den Ordner oder das Deck noch gibt und das
  /// Spiel des Decks gescannt wird; sonst die Bibliothek.
  ScanTarget valid(ScanSession library, TradeStore? trade) {
    if (folderId != null) return library.folder(folderId) == null ? const ScanTarget.library() : this;
    if (deckId != null) return deckOf(trade) == null ? const ScanTarget.library() : this;
    return this;
  }

  /// Das Deck dieses Ziels, wenn es zur Wahl steht.
  Deck? deckOf(TradeStore? trade) {
    final id = deckId;
    if (id == null || trade == null) return null;
    return scanDecks(trade).where((d) => d.id == id).firstOrNull;
  }

  @override
  bool operator ==(Object other) =>
      other is ScanTarget && other.folderId == folderId && other.deckId == deckId && other.side == side;

  @override
  int get hashCode => Object.hash(folderId, deckId, side);
}

/// Die Decks, in die sich scannen lässt: die angezeigten, deren Spiel der
/// Scan auch liest.
List<Deck> scanDecks(TradeStore trade) => [
      for (final d in trade.decks)
        if (activeGames.contains(d.game)) d,
    ];

/// Eine Karte, die der Scan in ein Deck gelegt hat: das Deck, der Bereich
/// und die Version, unter der sie dort steht.
class DeckAdd {
  DeckAdd(this.deck, this.zone, this.card);

  final Deck deck;
  final DeckZone zone;
  CardCandidate card;

  /// Je gescanntem Exemplar, ob das Deck dadurch um eine Karte gewachsen
  /// ist. Sonst hat das Exemplar eine Karte gedeckt, die schon auf der
  /// Liste stand. Daran hängt, was „eine weniger“ zurücknimmt.
  final List<bool> grew = [];
}

/// Was mit einer gescannten Karte geschieht, wenn ein Deck das Ziel ist.
///
/// In die Bibliothek kommt sie immer. Im Deck gilt „erst füllen“: Fehlt dem
/// Deck noch ein Exemplar dieser Karte, deckt der Scan es; die Liste bleibt,
/// wie sie ist. So lässt sich ein Deck, dessen Liste schon steht, Karte für
/// Karte abhaken, ohne dass sich etwas verdoppelt. Erst wenn nichts mehr
/// fehlt, kommt die Karte als weiteres Exemplar in den gewählten Bereich,
/// mit ihrer Version: So zählt das Deck sie als vorhanden.
extension ScanIntoDeck on TradeStore {
  /// Deckt ein weiteres Exemplar von [card] eine Karte, die dem Deck noch
  /// fehlt? Zu fragen, bevor das Exemplar in der Bibliothek liegt.
  ///
  /// Es zählt, was das Deck selbst als fehlend zeigt ([lines]): jede Zeile
  /// dieser Karte, gleich in welchem Bereich und in welcher Version. Denn
  /// sobald das Exemplar in der Bibliothek liegt, rechnet das Deck es dieser
  /// Zeile an, auch in einem anderen Druck (seit 1.21.7). Bis 1.29.1 zählte
  /// nur der gewählte Bereich und die genaue Version: Stand der Umschalter
  /// noch auf „Side“, bekam das Side Deck die Karte ein zweites Mal, obwohl
  /// sie nur im Extra Deck fehlte, und das Deck hatte eine Karte zu viel
  /// (Stove, 17.12.2026: „von 69 auf 71“).
  bool scanCovers(Deck deck, CardCandidate card) {
    final key = TradeStore.nameKey(deck.game, card.name);
    return lines(deck).any((l) => l.missing > 0 && TradeStore.nameKey(deck.game, l.name) == key);
  }

  /// Beginnt das Ablegen von [card] im Deck von [goal], bevor die Karte in
  /// der Bibliothek liegt. Null, wenn kein Deck das Ziel ist oder die Karte
  /// zu einem anderen Spiel gehört als das Deck.
  DeckAdd? scanBegin(ScanTarget goal, CardCandidate card) {
    final deck = goal.deckOf(this);
    if (deck == null || deck.game != card.game) return null;
    return DeckAdd(deck, goal.zone, card)..grew.add(!scanCovers(deck, card));
  }

  /// Schließt [scanBegin] ab, sobald die Karte als [entry] in der Bibliothek
  /// liegt: Wächst das Deck, steht sie jetzt dort.
  void scanCommit(DeckAdd add, SessionEntry entry) {
    add.card = entry.card;
    if (add.grew.last) addCard(add.deck, entry.card.name, version: entry.card, zone: add.zone);
  }

  /// Ändert die Stückzahl einer eben gescannten Karte um eins nach oben
  /// oder unten: Die Bibliothek zieht gleich, das Deck nach derselben Regel
  /// wie beim Scan. „Eine weniger“ nimmt das letzte Exemplar zurück.
  void scanStep(DeckAdd add, ScanSession library, SessionEntry entry, int delta) {
    if (delta > 0) {
      final grows = !scanCovers(add.deck, add.card);
      library.setQuantity(entry, entry.quantity + 1);
      if (grows) addCard(add.deck, add.card.name, version: add.card, zone: add.zone);
      add.grew.add(grows);
    } else if (delta < 0) {
      library.setQuantity(entry, entry.quantity - 1);
      if (add.grew.isNotEmpty && add.grew.removeLast()) {
        removeCard(add.deck, add.card.name, version: add.card, zone: add.zone);
      }
    }
  }

  /// Die Karte hat in der Bibliothek die Version gewechselt: Eine Zeile des
  /// Decks, die auf die alte Version festgelegt war, wechselt mit.
  void scanSwap(DeckAdd add, CardCandidate to) {
    if (ScanSession.sameCard(add.card, to)) return;
    swapVersion(add.deck, add.card.name, from: add.card, to: to, zone: add.zone);
    add.card = to;
  }

  /// Wie viele Karten im Bereich des Ziels stehen und wie viele davon in
  /// der Bibliothek liegen. Ohne [side] zählt das ganze Deck.
  ({int listed, int owned}) scanProgress(Deck deck, {bool? side}) {
    var listed = 0, owned = 0;
    for (final l in lines(deck)) {
      if (side != null && (l.zone == DeckZone.side) != side) continue;
      listed += l.quantity;
      owned += l.quantity - l.missing;
    }
    return (listed: listed, owned: owned);
  }
}

/// „12 Karten“.
String cardsCount(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

/// Name und Symbol des Modus „Nur scannen“, überall dieselben.
String get scanOnlyLabel => tr('Nur scannen', 'Scan only');
/// Sagt, dass ein Deck jede Karte dazubekommt: Die Regel „erst füllen“ gilt
/// hier nicht ([ScanOnlyIntoDeck]), und sonst steht das nirgends im Blatt.
String get scanOnlyHint => tr('Nichts kommt in die Bibliothek, ein Deck bekommt jede Karte dazu',
    'Nothing goes into the library; a deck gets every card added');
const IconData scanOnlyIcon = Icons.visibility_outlined;

/// Ob „Nur scannen“ gilt, wie gespeichert.
bool scanOnlyOn(AppDb db) => db.meta(AppSettings.scanOnlyKey) == '1';

/// Stellt „Nur scannen“ um: über die Einstellungen, wenn es sie hier gibt
/// (sie melden es weiter), sonst direkt.
void setScanOnly(AppDb db, AppSettings? settings, bool value) =>
    settings != null ? settings.scanOnly = value : db.setMeta(AppSettings.scanOnlyKey, value ? '1' : null);

/// Eine mit „Nur scannen“ gelesene Karte. Sie liegt nicht in der Bibliothek;
/// ist ein Deck das Ziel, hat der Scan sie dort eingetragen.
class ScannedCard {
  ScannedCard(this.card, this.alternatives, {this.deck, this.zone = DeckZone.main, this.count = 0});

  CardCandidate card;

  /// Die anderen Versionen, die der Scan für möglich hielt, zum Wechseln.
  final List<CardCandidate> alternatives;

  /// Das Deck, in dem die Karte jetzt steht, mit Bereich, und wie viele
  /// Exemplare der Scan dort eingetragen hat. Ohne Deck wurde sie nur gezeigt.
  final Deck? deck;
  final DeckZone zone;
  int count;
}

/// Was mit einer Karte geschieht, die mit „Nur scannen“ gelesen wurde: In
/// die Bibliothek kommt sie nicht. Ist ein Deck ihres Spiels das Ziel, kommt
/// sie dort als weiteres Exemplar dazu, mit ihrer Version. Die Regel „erst
/// füllen“ gilt hier nicht: Ohne Exemplar in der Bibliothek gibt es nichts
/// abzuhaken, der Scan schreibt die Liste.
extension ScanOnlyIntoDeck on TradeStore {
  /// Trägt die gelesene Karte ein, wenn ein Deck ihres Spiels das Ziel ist.
  /// [last] ist die Karte davor: Wird dieselbe noch einmal ins selbe Deck
  /// gescannt, zählt sie dort weiter („2“ statt wieder „1“), und ein
  /// Versionswechsel danach gilt beiden Exemplaren.
  ScannedCard scanOnly(ScanTarget goal, CardCandidate card, List<CardCandidate> candidates, {ScannedCard? last}) {
    final target = goal.deckOf(this);
    final deck = target != null && target.game == card.game ? target : null;
    if (deck != null) addCard(deck, card.name, version: card, zone: goal.zone);
    if (deck != null &&
        last != null &&
        last.deck?.id == deck.id &&
        last.zone == goal.zone &&
        ScanSession.sameCard(last.card, card)) {
      return last..count += 1;
    }
    return ScannedCard(
      card,
      candidates.length > 1 ? candidates : const [],
      deck: deck,
      zone: goal.zone,
      count: deck == null ? 0 : 1,
    );
  }

  /// Ein Exemplar mehr oder weniger im Deck. Bei null ist die Karte wieder
  /// heraus.
  void scanOnlyStep(ScannedCard seen, int delta) {
    final deck = seen.deck;
    if (deck == null || delta == 0) return;
    if (delta > 0) {
      addCard(deck, seen.card.name, version: seen.card, zone: seen.zone);
      seen.count++;
    } else if (seen.count > 0) {
      removeCard(deck, seen.card.name, version: seen.card, zone: seen.zone);
      seen.count--;
    }
  }

  /// Die Karte ist eine andere Version: Im Deck wechseln genau die
  /// Exemplare, die der Scan eingetragen hat. Was von der alten Version
  /// schon vorher in der Liste stand, bleibt.
  void scanOnlySwap(ScannedCard seen, CardCandidate to) {
    final deck = seen.deck;
    if (deck != null && seen.count > 0 && !ScanSession.sameCard(seen.card, to)) {
      removeCard(deck, seen.card.name, version: seen.card, quantity: seen.count, zone: seen.zone);
      addCard(deck, to.name, version: to, quantity: seen.count, zone: seen.zone);
    }
    seen.card = to;
  }
}

/// Symbol der Bibliothek, wie im Reiter unten.
const IconData _libraryIcon = Icons.collections_bookmark_outlined;
const IconData _folderIcon = Icons.folder_outlined;
const IconData _deckIcon = Icons.layers_outlined;

/// Kleine Anzeige im Kamerabild, wohin die Karten gehen. Antippen öffnet
/// die Auswahl. Sie sieht aus wie die Anzeige der Kamera gegenüber.
class TargetPill extends StatelessWidget {
  const TargetPill({
    super.key,
    required this.target,
    required this.library,
    required this.trade,
    this.onTap,
    this.showZone = true,
    this.only = false,
  });

  final ScanTarget target;
  final ScanSession library;
  final TradeStore? trade;
  final VoidCallback? onTap;

  /// „Nur scannen“ ist an. Ohne Deck als Ziel legt der Scan dann nichts ab:
  /// Die Anzeige sagt das statt des Ziels.
  final bool only;

  /// Nennt den Bereich des Decks, wenn es nicht das Hauptdeck ist. Aus, wo
  /// daneben der [ZoneSwitch] steht: Der zeigt ihn schon.
  final bool showZone;

  @override
  Widget build(BuildContext context) {
    final deck = target.deckOf(trade);
    final folder = library.folder(target.folderId);
    final look = only && deck == null;
    final name = look ? scanOnlyLabel : deck?.name ?? folder?.name ?? tr('Bibliothek', 'Library');
    final zone = showZone && deck != null && target.side ? DeckZone.side.label(deck.game) : null;
    final icon = look
        ? scanOnlyIcon
        : deck != null
            ? _deckIcon
            : folder != null
                ? _folderIcon
                : _libraryIcon;
    final accent = Theme.of(context).colorScheme.primary;
    // Ein Ordner oder Deck als Ziel fällt auf: Wer es vergessen hat, sieht
    // es. Ebenso „Nur scannen“.
    final special = deck != null || folder != null || look;
    const text = TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, height: 1);
    return Semantics(
      label: tr('Scannen in: ', 'Scan to: ') + [name, ?zone].join(', '),
      button: onTap != null,
      excludeSemantics: true,
      child: Material(
        color: Colors.black38,
        shape: StadiumBorder(side: BorderSide(color: special ? accent : Colors.white24)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: special ? accent : Colors.white),
                const SizedBox(width: 5),
                Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text)),
                if (zone != null) Text(' · $zone', maxLines: 1, style: text),
                const Padding(
                  padding: EdgeInsets.only(left: 3),
                  child: Icon(Icons.expand_more, size: 16, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Umschalter neben dem Ziel, in welchen Bereich des Decks gescannt wird:
/// links das Hauptdeck (bei Yu-Gi-Oh entscheidet die Karte selbst zwischen
/// Main und Extra Deck), rechts Side Deck oder Sideboard. Er steht da,
/// solange ein Deck das Ziel ist: So wechselt man beim Einscannen eines
/// Decks mit einem Tippen vom Main ins Side Deck (Stove, 17.12.2026: „es
/// fehlt noch die Funktion, dass man das Side Deck scannen kann“; die Wahl
/// stand bis dahin nur im Blatt „Scannen in“).
class ZoneSwitch extends StatelessWidget {
  const ZoneSwitch({super.key, required this.game, required this.side, required this.onChanged});

  final Game game;

  /// Ins Side Deck oder Sideboard.
  final bool side;
  final ValueChanged<bool> onChanged;

  /// Ausgeschrieben, für Tooltip und Vorlesen.
  static String zoneName(Game game, {required bool side}) => side
      ? DeckZone.side.label(game)
      : game == Game.yugioh
          ? tr('Main und Extra Deck', 'Main and Extra Deck')
          : DeckZone.main.label(game);

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    Widget segment(bool value) {
      final on = side == value;
      final name = zoneName(game, side: value);
      return Tooltip(
        message: name,
        child: Semantics(
          label: tr('Scannen in: ', 'Scan to: ') + name,
          button: true,
          selected: on,
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey(value ? 'scan-bereich-side' : 'scan-bereich-main'), // l10n-ok
            onTap: on ? null : () => onChanged(value),
            child: Container(
              height: 34,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              color: on ? s.primaryContainer : Colors.transparent,
              child: Text(
                // In beiden Spielen und Sprachen so gesagt.
                value ? 'Side' : 'Main', // l10n-ok
                maxLines: 1,
                style: TextStyle(
                  color: on ? s.onPrimaryContainer : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.black38,
      shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
      clipBehavior: Clip.antiAlias,
      child: Row(mainAxisSize: MainAxisSize.min, children: [segment(false), segment(true)]),
    );
  }
}

/// Lässt wählen, wohin der Scan die Karten legt: in die Bibliothek, dort in
/// einen Ordner, oder zusätzlich in ein Deck. Ordner und Decks lassen sich
/// hier auch gleich anlegen; ein neues Deck bekommt [game], das Spiel, auf
/// dem der Scan steht (ohne: Auto).
Future<ScanTarget?> pickScanTarget(
  BuildContext context, {
  required ScanSession library,
  required TradeStore? trade,
  required ScanTarget current,
  bool only = false,
  ValueChanged<bool>? onOnly,
  Game? game,
}) =>
    showModalBottomSheet<ScanTarget>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) =>
          _TargetSheet(library: library, trade: trade, current: current, only: only, onOnly: onOnly, game: game),
    );

class _TargetSheet extends StatefulWidget {
  const _TargetSheet({
    required this.library,
    required this.trade,
    required this.current,
    required this.only,
    required this.onOnly,
    required this.game,
  });

  final ScanSession library;
  final TradeStore? trade;
  final ScanTarget current;
  final Game? game;

  /// „Nur scannen“ beim Öffnen und der Weg, es umzustellen. Ohne [onOnly]
  /// steht der Schalter nicht da.
  final bool only;
  final ValueChanged<bool>? onOnly;

  @override
  State<_TargetSheet> createState() => _TargetSheetState();
}

class _TargetSheetState extends State<_TargetSheet> {
  /// Das Deck, dessen Bereiche gerade zur Wahl stehen.
  late int? _open = widget.current.deckId;
  late bool _only = widget.only;

  /// Die Zeile des gewählten Ziels. Beim Öffnen holt das Blatt sie ins
  /// Bild: Mit vielen Ordnern stand das gewählte Deck sonst erst nach dem
  /// Scrollen da.
  final GlobalKey _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _chosen.currentContext;
      if (row == null || !mounted) return;
      Scrollable.ensureVisible(row, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  /// Gibt der Zeile des gewählten Ziels den Schlüssel zum Herholen.
  Widget _mark(bool chosen, Widget row) => chosen ? KeyedSubtree(key: _chosen, child: row) : row;

  /// Wie viele Karten der Liste des Decks nicht in der Bibliothek liegen.
  static int _missing(TradeStore trade, Deck deck) {
    final p = trade.scanProgress(deck);
    return p.listed - p.owned;
  }

  void _pick(ScanTarget target) => Navigator.pop(context, target);

  Future<void> _newFolder() async {
    final name = await askFolderName(context, widget.library, title: tr('Neuer Ordner', 'New folder'));
    if (name == null || !mounted) return;
    final folder = widget.library.addFolder(name);
    if (folder != null) _pick(ScanTarget.folder(folder.id));
  }

  Future<void> _newDeck() async {
    final made = await createDeckFromPage(context, widget.trade!, game: widget.game);
    if (made == null || !mounted) return;
    _pick(ScanTarget.deck(made.$1.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final trade = widget.trade;
    final current = widget.current;
    Widget check(bool on) => on ? Icon(Icons.check, size: 20, color: s.primary) : const SizedBox(width: 20);

    return ListenableBuilder(
      listenable: Listenable.merge([widget.library, ?trade]),
      builder: (context, _) {
        final entries = widget.library.entries;
        final folders = widget.library.folders;
        final decks = trade == null ? const <Deck>[] : scanDecks(trade);
        final games = {for (final d in decks) d.game};
        return SheetBody(
          title: tr('Scannen in', 'Scan to'),
          // Oben, wo man das Ziel wählt (Stove, 17.12.2026): Der Schalter
          // gilt für jedes Ziel und bleibt offen, bis man eines antippt
          // oder das Blatt schließt. Er bleibt unter der Überschrift stehen,
          // auch wenn das Blatt zum gewählten Ziel weiter unten springt.
          pinned: widget.onOnly == null
              ? null
              : Group(
                  children: [
                    GroupSwitch(
                      key: const ValueKey('nur-scannen'), // l10n-ok
                      title: scanOnlyLabel,
                      subtitle: scanOnlyHint,
                      value: _only,
                      onChanged: (v) {
                        setState(() => _only = v);
                        widget.onOnly!(v);
                      },
                    ),
                  ],
                ),
          children: [
            if (widget.onOnly != null) const SizedBox(height: Space.m),
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('ziel-bibliothek'), // l10n-ok
                  leading: const Icon(_libraryIcon, size: 22),
                  title: tr('Bibliothek', 'Library'),
                  subtitle: cardsSummary(entries),
                  trailing: check(current.isLibrary),
                  onTap: () => _pick(const ScanTarget.library()),
                ),
              ],
            ),
            Group(
              title: tr('Ordner', 'Folders'),
              children: [
                for (final f in folders)
                  _mark(
                    current.folderId == f.id,
                    GroupRow(
                      key: ValueKey('ziel-ordner-${f.id}'), // l10n-ok
                      leading: const Icon(_folderIcon, size: 22),
                      title: f.name,
                      subtitle: cardsSummary(entries.where((e) => e.folderId == f.id)),
                      trailing: check(current.folderId == f.id),
                      onTap: () => _pick(ScanTarget.folder(f.id)),
                    ),
                  ),
                GroupRow(
                  key: const ValueKey('ziel-ordner-neu'), // l10n-ok
                  leading: Icon(Icons.create_new_folder_outlined, size: 22, color: s.primary),
                  title: tr('Neuer Ordner', 'New folder'),
                  action: true,
                  onTap: _newFolder,
                ),
              ],
            ),
            if (trade != null)
              Group(
                title: 'Decks',
                // Mit „Nur scannen“ sagt der Schalter oben schon, was gilt.
                footer: _only
                    ? null
                    : tr(
                        'Jede gescannte Karte kommt in die Bibliothek. Im Deck füllt sie zuerst, was auf der Liste noch fehlt, sonst kommt sie dazu.',
                        'Every scanned card goes into the library. In a deck it first fills what the list still lacks; otherwise it is added.',
                      ),
                children: [
                  for (final d in decks) ...[
                    GroupRow(
                      key: ValueKey('ziel-deck-${d.id}'), // l10n-ok
                      leading: const Icon(_deckIcon, size: 22),
                      title: d.name,
                      subtitle: [
                        // Das Spiel steht nur dabei, wenn es etwas unterscheidet.
                        if (games.length > 1) d.game.label,
                        cardsCount(trade.cardCount(d) + trade.cardCount(d, side: true)),
                        // Was fehlt, zählt wie auf der Seite „Decks“: Das füllt
                        // der Scan zuerst. „Nur scannen“ schreibt nur die
                        // Liste, da zählt es nicht.
                        if ((_only ? 0 : _missing(trade, d)) case final n when n > 0)
                          tr('$n ${n == 1 ? 'fehlt' : 'fehlen'}', '$n missing'),
                      ].join(' · '),
                      trailing: Icon(_open == d.id ? Icons.expand_less : Icons.expand_more,
                          size: 20, color: s.onSurfaceVariant),
                      onTap: () => setState(() => _open = _open == d.id ? null : d.id),
                    ),
                    // Aufgeklappt: die Bereiche des Decks. Bei Yu-Gi-Oh
                    // entscheidet die Karte selbst zwischen Main und Extra Deck.
                    if (_open == d.id)
                      for (final side in const [false, true])
                        _mark(
                          current.deckId == d.id && current.side == side,
                          GroupRow(
                            key: ValueKey('ziel-deck-${d.id}-${side ? 'side' : 'main'}'), // l10n-ok
                            leading: const SizedBox(width: 22),
                            title: ZoneSwitch.zoneName(d.game, side: side),
                            value: cardsCount(trade.cardCount(d, side: side)),
                            trailing: check(current.deckId == d.id && current.side == side),
                            onTap: () => _pick(ScanTarget.deck(d.id, side: side)),
                          ),
                        ),
                  ],
                  GroupRow(
                    key: const ValueKey('ziel-deck-neu'), // l10n-ok
                    leading: Icon(Icons.add, size: 22, color: s.primary),
                    title: tr('Neues Deck', 'New deck'),
                    action: true,
                    onTap: _newDeck,
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
