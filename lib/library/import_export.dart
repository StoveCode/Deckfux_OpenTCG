import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../data/card_lookup.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../share/collection_share.dart';
import '../share/shared_import.dart';
import 'csv_exchange.dart';

/// Blatt „Importieren“: Karten kommen als getippte oder eingefügte Liste,
/// als CSV-Datei aus einer anderen App oder als geteilte Sammlung aus
/// Deckfux. Liefert 'text', 'csv' oder 'shared'.
Future<String?> showImportSheet(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: tr('Importieren', 'Import'),
        children: [
          Group(
            footer: tr(
              'Die Karten kommen zur Bibliothek dazu. Was schon da ist, bleibt.',
              'The cards are added to the library. What is already there stays.',
            ),
            children: [
              GroupRow(
                leading: const Icon(Icons.playlist_add, size: 22),
                title: tr('Kartenliste einfügen', 'Paste card list'),
                subtitle: tr('Text, eine Karte pro Zeile', 'Text, one card per line'),
                onTap: () => Navigator.pop(context, 'text'),
              ),
              GroupRow(
                leading: const Icon(Icons.table_chart_outlined, size: 22),
                title: tr('CSV-Datei öffnen', 'Open CSV file'),
                subtitle: activeGames.contains(Game.magic)
                    ? tr('Aus ManaBox, Dragon Shield oder Delver Lens', 'From ManaBox, Dragon Shield or Delver Lens')
                    : tr('Aus Dragon Shield oder einer Tabelle', 'From Dragon Shield or a spreadsheet'),
                onTap: () => Navigator.pop(context, 'csv'),
              ),
              // Gemeinsam scannen: Wer mitscannt, teilt seine Sammlung, und
              // hier kommt sie dazu (Stove, 12.12.2026).
              GroupRow(
                key: const ValueKey('import-geteilt'), // l10n-ok
                leading: const Icon(Icons.people_outline, size: 22),
                title: tr('Geteilte Sammlung öffnen', 'Open shared collection'),
                subtitle: tr('Datei aus Deckfux, etwa vom gemeinsamen Scannen', 'File from Deckfux, e.g. from scanning together'),
                onTap: () => Navigator.pop(context, 'shared'),
              ),
            ],
          ),
        ],
      ),
    );

/// „, ohne 33 Proxys“: Proxys gehen nicht mit hinaus. Das Blatt sagt es,
/// statt ohne Erklärung weniger Karten zu nennen als die Liste.
String _withoutProxies(int n) =>
    n == 0 ? '' : tr(', ohne $n ${n == 1 ? 'Proxy' : 'Proxys'}', ', without $n ${n == 1 ? 'proxy' : 'proxies'}');

/// Blatt „Exportieren“: als Text in die Zwischenablage oder als CSV-Datei
/// für eine andere App. Liefert 'name', 'code', 'cardmarket', 'manabox'
/// oder 'dragonshield'. Exportiert wird, was gerade zu sehen ist ([count]
/// Karten, ohne die [proxies] Proxys darin); ManaBox steht nur zur Wahl,
/// wenn Magic-Karten dabei sind.
Future<String?> showExportSheet(
  BuildContext context, {
  required int count,
  required bool hasMagic,
  bool selection = false,
  int proxies = 0,
}) =>
    showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SheetBody(
        title: selection ? tr('Auswahl exportieren', 'Export selection') : tr('Exportieren', 'Export'),
        children: [
          // Die Beispiele zeigen eine Karte des Spiels, das exportiert wird.
          Group(
            title: tr('Als Text kopieren', 'Copy as text'),
            children: [
              GroupRow(
                leading: const Icon(Icons.content_copy_outlined, size: 22),
                title: tr('Nur Namen', 'Names only'),
                subtitle: hasMagic ? '2 Wall of Omens' : '3 Ash Blossom & Joyous Spring',
                onTap: () => Navigator.pop(context, 'name'),
              ),
              GroupRow(
                leading: const Icon(Icons.copy_all_outlined, size: 22),
                title: tr('Mit Set-Kürzel', 'With set code'),
                subtitle: hasMagic ? '2 Wall of Omens (ROE)' : '3 Ash Blossom & Joyous Spring (MACR)',
                onTap: () => Navigator.pop(context, 'code'),
              ),
              GroupRow(
                leading: const Icon(Icons.storefront_outlined, size: 22),
                title: tr('Cardmarket-Format', 'Cardmarket format'),
                subtitle: hasMagic
                    ? tr(
                        '2 Wall of Omens (Rise of the Eldrazi), für die Wants',
                        '2 Wall of Omens (Rise of the Eldrazi), for wants lists',
                      )
                    : tr(
                        '3 Ash Blossom & Joyous Spring (Maximum Crisis), für die Wants',
                        '3 Ash Blossom & Joyous Spring (Maximum Crisis), for wants lists',
                      ),
                onTap: () => Navigator.pop(context, 'cardmarket'),
              ),
            ],
          ),
          Group(
            title: tr('Als CSV-Datei', 'As CSV file'),
            // Gezählt wird wie im Kopf der Bibliothek: Karten, nicht Zeilen.
            footer: selection
                ? tr(
                    'Exportiert wird die Auswahl: $count ${count == 1 ? 'Karte' : 'Karten'}${_withoutProxies(proxies)}.',
                    'Exports the selection: ${count == 1 ? '1 card' : '$count cards'}${_withoutProxies(proxies)}.',
                  )
                : tr(
                    'Exportiert wird, was gerade angezeigt wird: $count ${count == 1 ? 'Karte' : 'Karten'}'
                        '${_withoutProxies(proxies)}.',
                    'Exports what is shown right now: ${count == 1 ? '1 card' : '$count cards'}${_withoutProxies(proxies)}.',
                  ),
            children: [
              if (hasMagic)
                GroupRow(
                  leading: const Icon(Icons.table_chart_outlined, size: 22),
                  title: tr('Für ManaBox', 'For ManaBox'),
                  subtitle: tr('Nur Magic-Karten', 'Magic cards only'),
                  onTap: () => Navigator.pop(context, 'manabox'),
                ),
              GroupRow(
                leading: const Icon(Icons.table_chart_outlined, size: 22),
                title: tr('Für Dragon Shield', 'For Dragon Shield'),
                subtitle: tr('Mit Ordnern', 'With folders'),
                onTap: () => Navigator.pop(context, 'dragonshield'),
              ),
            ],
          ),
        ],
      ),
    );

/// Liest eine CSV-Datei aus einer anderen App in die Bibliothek und
/// schreibt die Bibliothek als CSV-Datei.
class CsvTransfer {
  CsvTransfer({required this.library, required this.lookup});

  final ScanSession library;
  final CardLookup lookup;

  /// Liefert den Text der gewählten Datei; null heißt abgebrochen. Tests
  /// ersetzen damit den Dateidialog.
  @visibleForTesting
  static Future<String?> Function()? pick;

  /// Gibt die geschriebene Datei weiter. Tests ersetzen damit das Teilen.
  @visibleForTesting
  static Future<void> Function(File file)? share;

  /// Der Ordner für die Datei, bis sie geteilt ist.
  @visibleForTesting
  static Future<Directory> Function() tempDir = getTemporaryDirectory;

  static Future<String?> _pickFile() async {
    final picked = await FilePicker.pickFiles(type: FileType.any);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null) return null;
    final bytes = await File(path).readAsBytes();
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // Aus einer Tabellenkalkulation gespeichert, ohne UTF-8.
      return latin1.decode(bytes);
    }
  }

  /// Nennt die Datei nur die Kennung des Drucks (so kann Delver Lens
  /// exportieren), kommen Name, Set und Nummer aus den Kartendaten auf dem
  /// Gerät, sonst von Scryfall.
  Future<CsvCard> _named(CsvCard row) async {
    final id = row.scryfallId;
    if (row.name.isNotEmpty || id == null) return row;
    final local = lookup.db.db.select('SELECT name, set_code, collector_number FROM mtg_prints WHERE id = ?', [id]);
    if (local.isNotEmpty) {
      return row.withPrint(
        name: local.first['name'] as String,
        setCode: (local.first['set_code'] as String?)?.toUpperCase(),
        number: local.first['collector_number'] as String?,
      );
    }
    if (!RegExp(r'^[0-9a-f-]{36}$').hasMatch(id)) return row;
    final card = await lookup.api.getJson(Uri.parse('https://api.scryfall.com/cards/$id'), nullOn400: true);
    if (card is! Map<String, dynamic> || card['name'] is! String) return row;
    return row.withPrint(
      name: card['name'] as String,
      setCode: (card['set'] as String?)?.toUpperCase(),
      number: card['collector_number'] as String?,
    );
  }

  /// Der ganze Weg vom Dateidialog bis in die Bibliothek. [busy] zeigt den
  /// Fortschritt (null räumt ihn weg), [toast] eine kurze Meldung, mit
  /// `undo` samt „Rückgängig“, [fallback] wählt die Version, wenn die Datei
  /// kein Set nennt. Sagt [stopped] ja, endet die Suche vor der nächsten
  /// Zeile, nach der letzten Zeile kommt keine Übersicht; übernommen ist bis
  /// dahin nichts.
  Future<void> import(
    BuildContext context, {
    required void Function(String? text) busy,
    required void Function(String text, {VoidCallback? undo}) toast,
    required CardCandidate? Function(ScanResult result, String name) fallback,
    required bool Function() stopped,
  }) async {
    final CsvFile file;
    try {
      final text = await (pick ?? _pickFile)();
      if (text == null) return;
      // Die eigenen Dateien kennt die App an ihrer Kennung: Sie sagt, wo sie
      // hingehören, statt eine fehlende Spalte zu melden.
      if (text.contains('"tcg-collector-bibliothek"')) {
        return toast(tr(
          'Das ist eine Deckfux-Sicherung. Sie wird in den Einstellungen über „Sicherung importieren“ importiert.',
          'This is a Deckfux backup. Import it in Settings with “Import backup”.',
        ));
      }
      if (text.contains(SharedCollection.format)) {
        return toast(tr(
          'Das ist eine geteilte Sammlung. Öffne sie über „Geteilte Sammlung öffnen“.',
          'This is a shared collection. Open it with “Open shared collection”.',
        ));
      }
      file = CsvFile.read(text);
    } catch (e) {
      return toast(tr(
        'Die Datei ließ sich nicht lesen: ${e is FormatException ? e.message : e}',
        'Could not read the file: ${e is FormatException ? e.message : e}',
      ));
    }
    if (file.cards.isEmpty) {
      // Eine Datei voller Wunschlisten enthält Karten, nur keine, die man hat.
      final wish = file.wishRows;
      return toast(wish > 0
          ? tr(
              'Die Datei enthält nur Wunschlisten ($wish ${wish == 1 ? 'Zeile' : 'Zeilen'}). Sie bleiben draußen.',
              'The file contains only wish lists (${wish == 1 ? '1 row' : '$wish rows'}). They are left out.',
            )
          : tr('In der Datei steht keine Karte.', 'The file contains no cards.'));
    }
    if (!context.mounted) return;
    final game = await _gameOf(context, file, toast);
    if (game == null || !context.mounted) return;

    final matches = <CsvMatch>[];
    final missing = <CsvCard>[];
    final searched = <String, ScanResult>{};
    // Eine ganze Sammlung dauert: Sperrt sich das Gerät, hält es die Suche an.
    final complete = await KeepAwake.during(() async {
      for (var i = 0; i < file.cards.length; i++) {
        if (stopped()) return false;
        var row = file.cards[i];
        // Die Nummer vor dem Nachschlagen: Nennt die Zeile nur die Kennung
        // des Drucks, kommt ihr Name womöglich erst aus dem Netz.
        final label = row.name.isEmpty ? '' : ': ${row.name}';
        busy(tr('Suche ${i + 1} von ${file.cards.length}$label', 'Searching ${i + 1} of ${file.cards.length}$label'));
        try {
          row = await _named(row);
          if (row.name.isEmpty) {
            missing.add(row);
            continue;
          }
          // Deutsche Yu-Gi-Oh-Karten tragen den deutschen Druckcode
          // (LOB-DE005), wie nach dem Wechsel der Sprache im Kartenblatt.
          final german = game == Game.yugioh && row.language == 'DE';
          final result = searched['${row.name}|$german'] ??=
              await lookup.searchByName(game, row.name, maxVersions: 100000, language: german ? 'DE' : null);
          final match = matchCsvCard(row, result, () => fallback(result, row.name));
          match == null ? missing.add(row) : matches.add(match);
        } catch (_) {
          missing.add(row);
        }
      }
      // „Abbrechen“ während der Suche der letzten Zeile: Die Suche läuft
      // noch zu Ende, die Übersicht kommt aber nicht mehr.
      return !stopped();
    });
    busy(null);
    if (!complete || !context.mounted) return;
    final ok = await _confirm(context, file, matches, missing);
    if (ok != true) return;
    // Was dazukam, je Eintrag mit Stückzahl: So nimmt „Rückgängig“ genau
    // das wieder heraus.
    final added = <(SessionEntry, int)>[];
    library.bulk(() {
      // In der Reihenfolge der Datei: Die erste Zeile steht danach oben.
      for (final m in matches.reversed) {
        final entry = library.add(
          m.card,
          alternatives: m.alternatives,
          versionOpen: m.versionOpen,
          quantity: m.row.quantity,
          language: m.row.language,
          folderId: m.row.folder == null ? null : library.addFolder(m.row.folder!)?.id,
          condition: m.row.condition,
          // Foil gibt es so nur bei Magic (Stove: „foil gibt es in der art
          // nicht für yugi nur rarety“); bei Yu-Gi-Oh ließe es sich nirgends
          // wieder abschalten.
          foil: game == Game.magic && m.row.foil,
          buyPrice: m.row.buyPrice,
        );
        added.add((entry, m.row.quantity));
      }
    });
    final n = matches.fold<int>(0, (s, m) => s + m.row.quantity);
    toast(
      tr('$n ${n == 1 ? 'Karte' : 'Karten'} hinzugefügt.', n == 1 ? '1 card added.' : '$n cards added.'),
      undo: () => undoSharedImport(library, added),
    );
  }

  /// Das Spiel der Datei. Steht es fest und ist abgewählt, gibt es nichts
  /// zu tun; steht es nicht fest und sind beide Spiele gewählt, fragt die
  /// App einmal.
  Future<Game?> _gameOf(BuildContext context, CsvFile file, void Function(String) toast) async {
    final fixed = file.game;
    if (fixed != null) {
      if (activeGames.contains(fixed)) return fixed;
      toast(tr(
        'Die Datei enthält ${fixed.label}-Karten. ${fixed.label} ist in den Einstellungen unter „Spiele“ abgewählt.',
        'The file contains ${fixed.label} cards. ${fixed.label} is turned off in Settings under “Games”.',
      ));
      return null;
    }
    if (onlyGame != null) return onlyGame;
    var game = activeGames.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('Welches Spiel?', 'Which game?')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr(
                'Die Datei nennt das Spiel nicht.',
                'The file does not name the game.',
              )),
              const SizedBox(height: Space.m),
              SegmentedButton<Game>(
                showSelectedIcon: false,
                segments: [for (final g in activeGames) ButtonSegment(value: g, label: SegmentLabel(g.label))],
                selected: {game},
                onSelectionChanged: (s) => setLocal(() => game = s.first),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Weiter', 'Continue'))),
          ],
        ),
      ),
    );
    return ok == true ? game : null;
  }

  /// Zeigt, was in der Datei steht, bevor etwas in die Bibliothek kommt.
  Future<bool?> _confirm(BuildContext context, CsvFile file, List<CsvMatch> matches, List<CsvCard> missing) {
    final n = matches.fold<int>(0, (s, m) => s + m.row.quantity);
    final open = matches.where((m) => m.versionOpen).length;
    final folders = {for (final m in matches) ?m.row.folder}.length;
    // Wer dieselbe Datei ein zweites Mal einliest, hätte alles doppelt: Das
    // steht vorher da, nicht erst an den Stückzahlen in der Bibliothek.
    final have = library.entries;
    final again = matches
        .where((m) => have.any((e) =>
            ScanSession.sameCard(e.card, m.card) && e.condition == m.row.condition && e.language == m.row.language))
        .fold<int>(0, (s, m) => s + m.row.quantity);
    final theme = Theme.of(context);
    String rows(int k) => tr(k == 1 ? '1 Zeile' : '$k Zeilen', k == 1 ? '1 row' : '$k rows');
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(file.source.label == null
            ? tr('CSV-Datei', 'CSV file')
            : tr('Datei aus ${file.source.label}', 'File from ${file.source.label}')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                matches.isEmpty
                    ? tr('Keine Karte der Datei wurde gefunden.', 'None of the cards in the file were found.')
                    : tr(
                        '$n ${n == 1 ? 'Karte' : 'Karten'} in ${rows(matches.length)} gefunden.',
                        '${n == 1 ? '1 card' : '$n cards'} found in ${rows(matches.length)}.',
                      ),
              ),
              if (again > 0) ...[
                const SizedBox(height: Space.s),
                Text(tr(
                  '$again davon ${again == 1 ? 'liegt' : 'liegen'} schon in der Bibliothek und '
                      '${again == 1 ? 'kommt' : 'kommen'} noch einmal dazu.',
                  '${again == 1 ? '1 of them is' : '$again of them are'} already in the library and will be added again.',
                )),
              ],
              if (folders > 0) ...[
                const SizedBox(height: Space.s),
                Text(tr(
                  folders == 1 ? 'Der Ordner der Datei wird übernommen.' : 'Die $folders Ordner der Datei werden übernommen.',
                  folders == 1 ? 'The folder from the file is kept.' : 'The $folders folders from the file are kept.',
                )),
              ],
              if (open > 0) ...[
                const SizedBox(height: Space.s),
                Text(tr(
                  open == 1
                      ? 'Bei 1 Zeile legt die Datei die Version nicht fest. Sie steht danach als „Version ungeprüft“ in der Bibliothek.'
                      : 'Bei $open Zeilen legt die Datei die Version nicht fest. Sie stehen danach als „Version ungeprüft“ in der Bibliothek.',
                  open == 1
                      ? 'For 1 row the file does not pin down the version. It shows as “Version unverified” in the library.'
                      : 'For $open rows the file does not pin down the version. They show as “Version unverified” in the library.',
                )),
              ],
              if (file.wishRows > 0) ...[
                const SizedBox(height: Space.s),
                Text(tr(
                  file.wishRows == 1
                      ? '1 Zeile aus einer Wunschliste bleibt draußen.'
                      : '${file.wishRows} Zeilen aus Wunschlisten bleiben draußen.',
                  file.wishRows == 1
                      ? '1 row from a wish list is left out.'
                      : '${file.wishRows} rows from wish lists are left out.',
                )),
              ],
              if (missing.isNotEmpty) ...[
                const SizedBox(height: Space.m),
                Text(
                  tr('${rows(missing.length)} nicht gefunden:', '${rows(missing.length)} not found:'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: Space.xs),
                Text(
                  [
                    for (final c in missing.take(200))
                      tr('Zeile ${c.line}: ', 'Row ${c.line}: ') +
                          (c.name.isEmpty ? (c.scryfallId ?? '') : c.name) +
                          (c.setCode == null ? '' : ' (${c.setCode})'),
                    if (missing.length > 200) '…',
                  ].join('\n'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        actions: matches.isEmpty
            ? [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))]
            : [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(tr('Hinzufügen', 'Add')),
                ),
              ],
      ),
    );
  }

  /// Kennung des Drucks bei Scryfall, wenn die Kartendaten auf dem Gerät
  /// liegen. Mit ihr findet ManaBox die Version ohne Umweg über Namen.
  String? _scryfallId(CardCandidate card) {
    final set = card.setCode, number = card.collectorNumber;
    if (card.game != Game.magic || set == null || number == null) return null;
    final rows = lookup.db.db.select(
      "SELECT id FROM mtg_prints WHERE set_code = ? AND collector_number = ? ORDER BY lang = 'en' DESC LIMIT 1",
      [set.toLowerCase(), number],
    );
    return rows.isEmpty ? null : rows.first['id'] as String?;
  }

  /// Schreibt [entries] als CSV-Datei für [target] und gibt sie zum Teilen
  /// oder Speichern weiter.
  Future<void> export(CsvSource target, List<SessionEntry> entries, {required void Function(String text) toast}) async {
    // Proxys bleiben draußen: Die andere App hielte sie für echte Karten
    // mit Wert.
    final shown = [
      for (final e in entries)
        if (!e.proxy && (target != CsvSource.manaBox || e.card.game == Game.magic)) e,
    ];
    if (shown.isEmpty) return toast(tr('Es gibt nichts zu exportieren.', 'There is nothing to export.'));
    try {
      final text = target == CsvSource.manaBox
          ? CsvExport.manaBox(shown, scryfallId: _scryfallId)
          : CsvExport.dragonShield(shown, folderName: library.folderName);
      final file = File(p.join((await tempDir()).path, CsvExport.fileName(target)));
      file.writeAsStringSync(text, flush: true);
      if (share != null) return share!(file);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')]));
    } catch (e) {
      toast(tr('Die Datei ließ sich nicht erstellen: $e', 'Could not create the file: $e'));
    }
  }
}
