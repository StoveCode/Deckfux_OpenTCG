import '../core/text_norm.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../data/card_lookup.dart';
import '../data/data_screen.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';

/// Minus, Stückzahl, Plus.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({super.key, required this.session, required this.entry});

  final ScanSession session;
  final SessionEntry entry;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Eine weniger',
          visualDensity: VisualDensity.compact,
          icon: Icon(entry.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity - 1),
        ),
        Text('${entry.quantity}', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: 'Eine mehr',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity + 1),
        ),
      ],
    );
  }
}

/// Lässt den Nutzer die Version eines Eintrags wechseln.
/// Lässt die Version eines Eintrags wählen. Gibt den Eintrag zurück, in dem
/// die Karte danach liegt (bei gleicher Version in einem anderen Eintrag ist
/// das jener), oder null, wenn nichts gewählt wurde.
Future<SessionEntry?> chooseVersion(BuildContext context, ScanSession session, SessionEntry entry) async {
  final picked = await showModalBottomSheet<CardCandidate>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
    builder: (context) => ResultSheet(
      result: ScanResult(
        game: entry.card.game,
        confidence: Confidence.auswahl,
        candidates: entry.alternatives,
        summary: 'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
      ),
      readout: entry.shown.displayName,
      onOpenCardmarket: null,
      onManualSearch: null,
    ),
  );
  return picked == null ? null : session.chooseVersion(entry, picked);
}

/// Die Kartenbibliothek: alle übernommenen Karten mit Stückzahl, Angaben zum
/// Exemplar, Einzelwert und Gesamtwert. Dazu Kopieren, Import und Sicherung.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.session,
    required this.cardmarket,
    required this.lookup,
    required this.trade,
  });

  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final CardLookup lookup;
  final TradeStore trade;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  Game? _game;
  String? _set;
  String _query = '';
  String? _busy;

  ScanSession get _lib => widget.session;

  List<SessionEntry> get _filtered => [
        for (final e in _lib.entries)
          if ((_game == null || e.card.game == _game) &&
              (_set == null || e.card.setName == _set) &&
              (_query.isEmpty ||
                  // Deutsch oder englisch, Umlaute und Großschreibung egal.
                  [e.card.name, e.card.printedName, e.card.germanName]
                      .any((n) => n != null && normName(n).contains(_query))))
            e,
      ];

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(String style) async {
    final list = _filtered;
    if (list.isEmpty) return _toast('Es gibt nichts zu kopieren.');
    await Clipboard.setData(ClipboardData(text: ScanSession.asText(list, style: style)));
    _toast('${list.length} Einträge kopiert.');
  }

  Future<void> _exportBackup() async {
    try {
      final dir = await getTemporaryDirectory();
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final file = File(p.join(dir.path, 'tcg-collector-sicherung-$day.json'));
      // Die Sicherung enthält die Bibliothek, die Decks und den Handel.
      await file.writeAsString(_lib.exportBackup(extra: widget.trade.exportBackup()), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/json')]));
    } catch (e) {
      _toast('Die Sicherung ließ sich nicht erstellen: $e');
    }
  }

  Future<void> _importBackup() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null || !mounted) return;
      final text = await File(path).readAsString();
      if (!mounted) return;
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sicherung einlesen'),
          content: const Text(
            'Soll die Sicherung Bibliothek, Decks und Handel ersetzen oder soll ihr Inhalt dazukommen?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Dazu')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ersetzen')),
          ],
        ),
      );
      if (replace == null) return;
      final n = _lib.importBackup(text, replace: replace);
      final (decks, trades) = widget.trade.importBackup(text, replace: replace);
      final parts = [
        '$n ${n == 1 ? 'Eintrag' : 'Einträge'} der Bibliothek',
        if (decks > 0) '$decks ${decks == 1 ? 'Deck' : 'Decks'}',
        if (trades > 0) '$trades ${trades == 1 ? 'Eintrag' : 'Einträge'} im Handel',
      ];
      _toast('${parts.join(', ')} eingelesen.');
    } catch (e) {
      _toast('Die Datei ließ sich nicht einlesen: ${e is FormatException ? e.message : e}');
    }
  }

  Future<void> _importText() async {
    var game = _game ?? Game.magic;
    final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted) return;
    final text = TextEditingController(text: clip);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Kartenliste einfügen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<Game>(
                showSelectedIcon: false,
                segments: [for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label))],
                selected: {game},
                onSelectionChanged: (s) => setLocal(() => game = s.first),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Eine Karte pro Zeile, zum Beispiel\n2 Wall of Omens\n1 Plains (ZEN)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Einfügen')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final lines = ScanSession.parseText(text.text);
    if (lines.isEmpty) return _toast('Keine Zeile erkannt.');
    var found = 0;
    final missing = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final (qty, name) = lines[i];
      if (mounted) setState(() => _busy = 'Suche ${i + 1} von ${lines.length}: $name');
      try {
        final r = await widget.lookup.searchByName(game, name);
        if (r.candidates.isEmpty || r.confidence == Confidence.nichtGefunden || r.confidence == Confidence.unsicher) {
          missing.add(name);
          continue;
        }
        // Eine Textliste nennt keine Version: zuletzt gewählte, sonst günstigste.
        var card = _lib.remembered(r.candidates);
        if (card == null) {
          for (final c in r.candidates) {
            final v = c.price?.value;
            if (v != null && (card?.price?.value == null || v < card!.price!.value!)) card = c;
          }
        }
        _lib.add(card ?? r.candidates.first,
            alternatives: r.candidates, versionOpen: r.candidates.length > 1, quantity: qty, language: 'EN');
        found++;
      } catch (_) {
        missing.add(name);
      }
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (missing.isEmpty) {
      _toast('$found Karten eingefügt.');
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$found eingefügt, ${missing.length} nicht gefunden'),
          content: SingleChildScrollView(child: Text(missing.join('\n'))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bibliothek leeren?'),
        content: Text('Alle ${_lib.count} Karten werden gelöscht. Das lässt sich nur mit einer Sicherung rückgängig machen.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leeren')),
        ],
      ),
    );
    if (ok == true) _lib.clear();
  }

  Future<void> _edit(SessionEntry e) async {
    final price = TextEditingController(text: e.buyPrice?.toStringAsFixed(2).replaceAll('.', ',') ?? '');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          void save() {
            _lib.update(e);
            setLocal(() {});
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CandidateTile(card: e.shown, trailing: QuantityStepper(session: _lib, entry: e)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: e.condition,
                          decoration: const InputDecoration(labelText: 'Zustand'),
                          items: [for (final c in cardConditions) DropdownMenuItem(value: c, child: Text(c))],
                          onChanged: (v) {
                            e.condition = v ?? e.condition;
                            save();
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: cardLanguages.contains(e.language) ? e.language : 'EN',
                          decoration: const InputDecoration(labelText: 'Sprache'),
                          items: [for (final c in cardLanguages) DropdownMenuItem(value: c, child: Text(c))],
                          onChanged: (v) {
                            e.language = v ?? e.language;
                            save();
                          },
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Foil'),
                    subtitle: e.card.game == Game.magic
                        ? Text('Wert als Foil: ${formatEuro(e.card.price?.foilValue)}')
                        : const Text('Bei Yu-Gi-Oh bestimmt die Version den Preis.'),
                    value: e.foil,
                    onChanged: (v) {
                      e.foil = v;
                      save();
                    },
                  ),
                  TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Einkaufspreis pro Stück', suffixText: '€'),
                    onChanged: (v) {
                      e.buyPrice = double.tryParse(v.trim().replaceAll(',', '.'));
                      _lib.update(e);
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (e.alternatives.length > 1)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.swap_horiz, size: 18),
                          label: Text(e.versionOpen ? 'Version prüfen' : 'Version ändern'),
                          onPressed: () async {
                            Navigator.pop(context);
                            await chooseVersion(this.context, _lib, e);
                          },
                        ),
                      if (e.card.cardmarketId != null)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Cardmarket'),
                          onPressed: () {
                            Navigator.pop(context);
                            widget.cardmarket.open(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
                          },
                        ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.sell_outlined, size: 18),
                        label: const Text('Zum Verkauf vormerken'),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.trade.offer(e);
                          _toast('Vorgemerkt mit ${formatEuro(e.unitValue)} als Preisvorschlag. Siehe Tab Verkauf.');
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Entfernen'),
                        onPressed: () {
                          Navigator.pop(context);
                          _lib.remove(e);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _lib,
      builder: (context, _) {
        final sets = <String>{
          for (final e in _lib.entries)
            if (_game == null || e.card.game == _game) e.card.setName,
        }.toList()
          ..sort();
        if (_set != null && !sets.contains(_set)) _set = null;
        final list = _filtered;
        final qty = list.fold<int>(0, (s, e) => s + e.quantity);
        final paid = list.fold<double>(0, (s, e) => s + (e.buyPrice ?? 0) * e.quantity);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Bibliothek'),
            actions: [
              IconButton(
                tooltip: 'Daten und Preise',
                icon: const Icon(Icons.storage),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => DataScreen(lookup: widget.lookup)),
                ),
              ),
              IconButton(tooltip: 'Kopieren', icon: const Icon(Icons.copy), onPressed: () => _copy('name')),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'code' => _copy('code'),
                  'cardmarket' => _copy('cardmarket'),
                  'text' => _importText(),
                  'export' => _exportBackup(),
                  'import' => _importBackup(),
                  'reload' => _lib.reload(),
                  _ => _clear(),
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'code', child: Text('Kopieren mit Set-Kürzel')),
                  PopupMenuItem(value: 'cardmarket', child: Text('Kopieren im Cardmarket-Format')),
                  PopupMenuItem(value: 'text', child: Text('Kartenliste einfügen')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'export', child: Text('Sicherung exportieren')),
                  PopupMenuItem(value: 'import', child: Text('Sicherung einlesen')),
                  PopupMenuItem(value: 'reload', child: Text('Preise neu einlesen')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'clear', child: Text('Bibliothek leeren')),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Name suchen',
                          prefixIcon: Icon(Icons.search),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = normName(v)),
                      ),
                    ),
                  ],
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final g in <Game?>[null, ...Game.values])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(g?.label ?? 'Alle'),
                          selected: _game == g,
                          onSelected: (_) => setState(() => _game = g),
                        ),
                      ),
                    if (sets.length > 1)
                      DropdownButton<String?>(
                        value: _set,
                        hint: const Text('Alle Sets'),
                        underline: const SizedBox.shrink(),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('Alle Sets')),
                          for (final s in sets) DropdownMenuItem<String?>(value: s, child: Text(s)),
                        ],
                        onChanged: (v) => setState(() => _set = v),
                      ),
                  ],
                ),
              ),
              if (_busy != null)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_busy!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
              Expanded(
                child: list.isEmpty
                    ? Center(
                        child: Text(_lib.entries.isEmpty
                            ? 'Noch keine Karte in der Bibliothek.\nScanne Karten oder füge eine Liste ein.'
                            : 'Kein Eintrag passt zum Filter.', textAlign: TextAlign.center),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 4),
                        itemBuilder: (context, i) {
                          final e = list[i];
                          return CandidateTile(
                            card: e.shown,
                            onTap: () => _edit(e),
                            subtitle: [
                              e.condition,
                              e.language,
                              if (e.foil) 'Foil',
                              if (e.versionOpen) 'Version ungeprüft',
                              if (e.buyPrice != null) 'gekauft für ${formatEuro(e.buyPrice)}',
                            ].join(' · '),
                            foil: e.foil,
                            trailing: QuantityStepper(session: _lib, entry: e),
                          );
                        },
                      ),
              ),
            ],
          ),
          bottomNavigationBar: Material(
            color: theme.colorScheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                [
                  '$qty ${qty == 1 ? 'Karte' : 'Karten'} · Wert ${formatEuro(ScanSession.valueOf(list))}',
                  if (paid > 0) 'bezahlt ${formatEuro(paid)}',
                  if (list.any((e) => e.unitValue == null)) 'teils ohne Preis',
                ].join(' · '),
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        );
      },
    );
  }
}
