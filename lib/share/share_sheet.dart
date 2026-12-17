import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/app_db.dart';
import '../library/library_filter.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'collection_share.dart';
import 'share_thumbs.dart';

/// Was geteilt wird: ein Spiel oder alle, bestimmte Ordner oder alle.
/// Proxys gehören nie dazu, sie sind keine Karten zum Tauschen.
class ShareChoice {
  ShareChoice({this.game, Set<int>? folders}) : folders = folders ?? {};

  /// Nur dieses Spiel; null für alle.
  Game? game;

  /// Nur diese Ordner, [LibraryFilter.noFolder] für Karten ohne Ordner.
  /// Leer heißt: alle Karten.
  final Set<int> folders;

  bool get everything => game == null && folders.isEmpty;

  bool matches(SessionEntry e) =>
      !e.proxy &&
      (game == null || e.card.game == game) &&
      (folders.isEmpty || folders.contains(e.folderId ?? LibraryFilter.noFolder));

  List<SessionEntry> pick(Iterable<SessionEntry> library) => [
        for (final e in library)
          if (matches(e)) e,
      ];

  /// Die Ordner, die zur Wahl stehen: mit Nummer, Name und Stückzahl, zuerst
  /// „Ohne Ordner“. Nur was im gewählten Spiel Karten hat. Eine Wahl gibt es
  /// erst ab zwei Zeilen.
  List<(int, String, int)> folderOptions(ScanSession library) {
    int count(int id) => library.entries
        .where((e) =>
            !e.proxy && (game == null || e.card.game == game) && (e.folderId ?? LibraryFilter.noFolder) == id)
        .fold(0, (n, e) => n + e.quantity);
    return [
      (LibraryFilter.noFolder, tr('Ohne Ordner', 'No folder'), count(LibraryFilter.noFolder)),
      for (final f in library.folders) (f.id, f.name, count(f.id)),
    ].where((o) => o.$3 > 0).toList();
  }

  /// Wie der Teil in der Datei heißt: „Magic“, „Tauschordner“ oder
  /// „Magic · Tauschordner, Kiste 2“. Null, wenn alles geteilt wird.
  String? label(ScanSession library) {
    final names = [
      for (final (id, name, _) in folderOptions(library))
        if (folders.contains(id)) name,
    ];
    final parts = [?game?.label, if (names.isNotEmpty) names.join(', ')];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// „214 Karten“.
String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

/// Das Blatt „Sammlung teilen“: Name, was geteilt wird, und der Knopf.
///
/// [game] und [folder] sind das, was die Bibliothek gerade zeigt; damit
/// beginnt die Auswahl. Die Wahl nach Spiel und Ordner steht nur da, wenn es
/// etwas zu wählen gibt. Mit [only] teilt das Blatt genau diese Einträge
/// (die Mehrfachauswahl der Bibliothek) und fragt nur nach dem Namen.
Future<void> showShareSheet(
  BuildContext context, {
  required ScanSession library,
  required AppDb db,
  Game? game,
  int? folder,
  List<SessionEntry>? only,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      builder: (context) => ShareSheet(library: library, db: db, game: game, folder: folder, only: only),
    );

class ShareSheet extends StatefulWidget {
  const ShareSheet({super.key, required this.library, required this.db, this.game, this.folder, this.only});

  final ScanSession library;
  final AppDb db;
  final Game? game;
  final int? folder;

  /// Nur diese Einträge teilen: die Mehrfachauswahl der Bibliothek.
  final List<SessionEntry>? only;

  /// Unter diesem Schlüssel merkt sich die App den Namen fürs nächste Mal.
  static const String ownerKey = 'teilen_name';

  /// Nimmt die fertige Seite mit ihrem Dateinamen entgegen. Tests ersetzen
  /// damit das Schreiben der Datei und das Teilen des Systems.
  @visibleForTesting
  static Future<void> Function(String fileName, String html)? deliver;

  /// Verkleinert die Bilder. Tests geben einen eigenen Bildspeicher mit.
  @visibleForTesting
  static ShareThumbs Function()? thumbs;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.db.meta(ShareSheet.ownerKey) ?? '');
  late final ShareChoice _choice;

  /// Die Datei entsteht gerade: wie viele Bilder von wie vielen fertig sind.
  bool _busy = false;
  int _done = 0;
  int _total = 0;

  ScanSession get _lib => widget.library;

  /// Die Nummern der Einträge einer festen Auswahl. Über die Nummer, nicht
  /// das Objekt: Kommen Preise an, liest die Bibliothek ihre Einträge neu.
  late final Set<int>? _onlyIds = widget.only == null ? null : {for (final e in widget.only!) ?e.id};

  /// Was geteilt wird: die feste Auswahl oder was Spiel und Ordner ergeben.
  List<SessionEntry> get _picked {
    final ids = _onlyIds;
    if (ids == null) return _choice.pick(_lib.entries);
    return [
      for (final e in _lib.entries)
        if (!e.proxy && ids.contains(e.id)) e,
    ];
  }

  /// Die Spiele, von denen es Karten zum Teilen gibt.
  List<Game> get _games => [
        for (final g in Game.values)
          if (_lib.entries.any((e) => !e.proxy && e.card.game == g)) g,
      ];

  @override
  void initState() {
    super.initState();
    _choice = ShareChoice(game: _games.length > 1 && _games.contains(widget.game) ? widget.game : null);
    final folder = widget.folder;
    final options = _choice.folderOptions(_lib);
    if (folder != null && options.length > 1 && options.any((o) => o.$1 == folder)) _choice.folders.add(folder);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _setGame(Game? g) => setState(() {
        _choice.game = g;
        // Ein gewählter Ordner kann im anderen Spiel leer sein.
        final there = {for (final o in _choice.folderOptions(_lib)) o.$1};
        _choice.folders.removeWhere((id) => !there.contains(id));
      });

  void _toggleFolder(int id, int options) => setState(() {
        if (!_choice.folders.remove(id)) _choice.folders.add(id);
        // Jeder Ordner einzeln gewählt ist dasselbe wie alle Karten.
        if (_choice.folders.length >= options) _choice.folders.clear();
      });

  Future<void> _share() async {
    final picked = _picked;
    if (picked.isEmpty || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final typed = _name.text.trim();
    widget.db.setMeta(ShareSheet.ownerKey, typed);
    final now = DateTime.now();
    final collection = SharedCollection.fromLibrary(
      typed.isEmpty ? tr('Unbekannt', 'Unknown') : typed,
      picked,
      now: now,
      // Eine Auswahl ist eine einmalige Liste, nicht der nächste Stand
      // derselben Sammlung. Mit der Uhrzeit im Teil ersetzt die zweite beim
      // Empfänger nicht die erste und wird auch nicht mit ihr verrechnet.
      part: _onlyIds == null ? _choice.label(_lib) : '${tr('Auswahl', 'Selection')} ${formatDateTime(now)}',
    );
    setState(() {
      _busy = true;
      _done = 0;
      _total = 0;
    });
    try {
      final thumbs = await (ShareSheet.thumbs?.call() ?? ShareThumbs()).build(
        [for (final e in collection.entries) ?e.shown.imageUrl],
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
        // Das Blatt ist zu: nicht weiterrechnen.
        stopped: () => !mounted,
      );
      if (thumbs == null || !mounted) return;
      final html = collection.toHtml(thumbs: thumbs);
      final deliver = ShareSheet.deliver;
      if (deliver != null) {
        navigator.pop();
        await deliver(collection.fileName, html);
        return;
      }
      final file = File(p.join((await getTemporaryDirectory()).path, collection.fileName));
      await file.writeAsString(html, flush: true);
      if (!mounted) return;
      navigator.pop();
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/html')]));
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr('Die Datei ließ sich nicht erstellen: $e', 'Could not create the file: $e')),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    // Mit einer festen Auswahl gibt es weder Spiel noch Ordner zu wählen.
    final fixed = _onlyIds != null;
    final games = fixed ? const <Game>[] : _games;
    final options = fixed ? const <(int, String, int)>[] : _choice.folderOptions(_lib);
    final count = _picked.fold<int>(0, (n, e) => n + e.quantity);
    final inGame =
        _lib.entries.where((e) => !e.proxy && (_choice.game == null || e.card.game == _choice.game)).fold<int>(0, (n, e) => n + e.quantity);
    Widget check(bool on) =>
        on ? Icon(Icons.check, size: 20, color: s.primary) : const SizedBox(width: 20);

    return SheetBody(
      title: fixed ? tr('Auswahl teilen', 'Share selection') : tr('Sammlung teilen', 'Share collection'),
      children: [
        // Bei nur einem Spiel gibt es nichts zu wählen.
        if (games.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.l),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: Space.s,
                children: [
                  for (final g in <Game?>[null, ...games])
                    ChoiceChip(
                      key: ValueKey('teilen-spiel-${g?.name ?? 'alle'}'), // l10n-ok
                      label: Text(g?.label ?? tr('Alle', 'All')),
                      selected: _choice.game == g,
                      onSelected: _busy ? null : (_) => _setGame(g),
                    ),
                ],
              ),
            ),
          ),
        // Ordner stehen nur zur Wahl, wenn die Karten an mehr als einem Ort liegen.
        if (options.length > 1)
          Group(
            children: [
              GroupRow(
                key: const ValueKey('teilen-alle'), // l10n-ok
                leading: const Icon(Icons.style_outlined, size: 22),
                title: tr('Alle Karten', 'All cards'),
                subtitle: _cards(inGame),
                trailing: check(_choice.folders.isEmpty),
                onTap: _busy ? null : () => setState(_choice.folders.clear),
              ),
              for (final (id, name, qty) in options)
                GroupRow(
                  key: ValueKey('teilen-ordner-$id'), // l10n-ok
                  leading: Icon(
                    id == LibraryFilter.noFolder ? Icons.folder_off_outlined : Icons.folder_outlined,
                    size: 22,
                  ),
                  title: name,
                  subtitle: _cards(qty),
                  trailing: check(_choice.folders.contains(id)),
                  onTap: _busy ? null : () => _toggleFolder(id, options.length),
                ),
            ],
          ),
        Group(
          footer: tr(
            'Eine Datei mit den Bildern der Karten, die jeder ohne App ansehen kann. In Deckfux öffnet sie sich '
                'als eigene Sammlung zum Ansehen; wer will, übernimmt sie von dort in seine Bibliothek. '
                'Einkaufspreise und Proxys stehen nicht darin.',
            'A file with the card images that anyone can view without the app. In Deckfux it opens as a '
                'separate collection to look at; from there it can be added to the library. '
                'Purchase prices and proxies are not included.',
          ),
          children: [
            GroupField(
              key: const ValueKey('teilen-name'), // l10n-ok
              label: tr('Dein Name', 'Your name'),
              controller: _name,
              hint: tr('steht in der Datei', 'shown in the file'),
            ),
          ],
        ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(value: _total == 0 ? null : _done / _total, minHeight: 4),
                ),
                const SizedBox(height: Space.s),
                Text(
                  _total == 0
                      ? tr('Datei wird erstellt …', 'Creating the file …')
                      : tr('Bilder werden vorbereitet: $_done von $_total', 'Preparing images: $_done of $_total'),
                  style: theme.textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: Space.l),
            child: FilledButton.icon(
              key: const ValueKey('teilen-los'), // l10n-ok
              onPressed: count == 0 ? null : _share,
              icon: Icon(theme.platform == TargetPlatform.iOS ? Icons.ios_share : Icons.share_outlined),
              label: Text(count == 0 ? tr('Teilen', 'Share') : tr('Teilen · ${_cards(count)}', 'Share · ${_cards(count)}')),
            ),
          ),
      ],
    );
  }
}
