import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'library_filter.dart';
import '../core/text_fields.dart';

/// Stückzahl und Wert in einer Zeile: „120 Karten · 310,00 €“, ohne Karten
/// [empty] (Vorgabe „Leer“).
String cardsSummary(Iterable<SessionEntry> entries, {String? empty}) {
  final qty = entries.fold<int>(0, (n, e) => n + e.quantity);
  if (qty == 0) return empty ?? tr('Leer', 'Empty');
  return '${tr('$qty ${qty == 1 ? 'Karte' : 'Karten'}', qty == 1 ? '1 card' : '$qty cards')}'
      ' · ${formatEuro(ScanSession.valueOf(entries))}';
}

/// Was das Ordnerblatt von seinem Bereich wissen muss. Die Bibliothek ordnet
/// Karten ([LibraryFolders]), die Decks ordnen sich selbst (`DeckFolders`);
/// das Blatt ist für beide dasselbe.
abstract class FolderBook {
  /// Meldet, wenn sich Ordner oder ihr Inhalt ändern.
  Listenable get changes;

  /// Die Ordner mit Nummer und Name, nach Namen geordnet.
  List<(int, String)> get folders;

  /// Die Zeile unter dem Namen: was im Ordner liegt. null meint alles,
  /// [LibraryFilter.noFolder] das, was in keinem Ordner liegt.
  String summary(int? folder);

  /// Die Zeile für alles, etwa „Alle Karten“, mit ihrem Symbol.
  String get allLabel;
  IconData get allIcon;

  /// Beispiel im Feld für den Namen und der Satz, der erklärt, wozu ein
  /// Ordner dient (solange es keinen gibt).
  String get nameExample;
  String get explanation;

  /// Legt einen Ordner an und gibt seine Nummer zurück.
  int? add(String name);

  void rename(int folder, String name);

  /// Die Rückfrage vor dem Löschen; null heißt: Der Ordner ist leer und
  /// verschwindet ohne Frage.
  String? deleteQuestion(int folder);

  void delete(int folder);
}

/// Die Ordner der Bibliothek: Orte, an denen Karten liegen.
class LibraryFolders implements FolderBook {
  const LibraryFolders(this.library, {this.game});

  final ScanSession library;

  /// Ist in der Bibliothek ein Spiel gewählt, zählen die Zeilen nur seine
  /// Karten: So viele zeigt die Liste danach. Das Löschen gilt weiter dem
  /// ganzen Ordner.
  final Game? game;

  @override
  Listenable get changes => library;

  @override
  List<(int, String)> get folders => [for (final f in library.folders) (f.id, f.name)];

  @override
  String summary(int? folder) {
    final shown = [for (final e in library.entries) if (game == null || e.card.game == game) e];
    return cardsSummary(switch (folder) {
      null => shown,
      LibraryFilter.noFolder => shown.where((e) => e.folderId == null),
      _ => shown.where((e) => e.folderId == folder),
    });
  }

  @override
  String get allLabel => tr('Alle Karten', 'All cards');

  @override
  IconData get allIcon => Icons.style_outlined;

  @override
  String get nameExample => tr('Kiste 1', 'Box 1');

  @override
  String get explanation => tr(
        'Ein Ordner ist der Ort, an dem Karten liegen, etwa eine Kiste oder eine Mappe.',
        'A folder is the place where you keep cards, such as a box or a binder.',
      );

  @override
  int? add(String name) => library.addFolder(name)?.id;

  @override
  void rename(int folder, String name) {
    if (library.folder(folder) case final f?) library.renameFolder(f, name);
  }

  @override
  String? deleteQuestion(int folder) {
    final name = library.folder(folder)?.name ?? '';
    final cards = library.entries.where((e) => e.folderId == folder).fold<int>(0, (n, e) => n + e.quantity);
    if (cards == 0) return null;
    return tr(
      '„$name“ wird gelöscht. ${cards == 1 ? 'Die Karte darin bleibt' : 'Die $cards Karten darin bleiben'} '
          'in der Bibliothek, danach ohne Ordner.',
      '“$name” will be deleted. ${cards == 1 ? 'The card in it stays' : 'The $cards cards in it stay'} '
          'in the library, without a folder.',
    );
  }

  @override
  void delete(int folder) {
    if (library.folder(folder) case final f?) library.deleteFolder(f);
  }
}

/// Fragt nach dem Namen eines Ordners der Bibliothek. [own] ist der Ordner,
/// der gerade umbenannt wird: Sein eigener Name gilt nicht als vergeben.
Future<String?> askFolderName(
  BuildContext context,
  ScanSession library, {
  required String title,
  String initial = '',
  LibraryFolder? own,
}) =>
    _askName(context, LibraryFolders(library), title: title, initial: initial, own: own?.id);

Future<String?> _askName(
  BuildContext context,
  FolderBook book, {
  required String title,
  String initial = '',
  int? own,
}) {
  final name = TextEditingController(text: initial);
  bool taken(String text) {
    final key = text.trim().toLowerCase();
    return book.folders.any((f) => f.$1 != own && f.$2.toLowerCase() == key);
  }

  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) {
        final clean = name.text.trim();
        final ok = clean.isNotEmpty && !taken(clean);
        return AlertDialog(
          title: Text(title),
          content: TextField(
            cursorHeight: Caret.height(context),
            selectionHeightStyle: Caret.selection,
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr('Name des Ordners', 'Folder name'),
              hintText: book.nameExample,
              errorText: taken(clean) ? tr('Diesen Ordner gibt es schon.', 'This folder already exists.') : null,
            ),
            onChanged: (_) => setLocal(() {}),
            onSubmitted: (_) {
              if (ok) Navigator.pop(context, clean);
            },
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(
              onPressed: ok ? () => Navigator.pop(context, clean) : null,
              child: Text(tr('Speichern', 'Save')),
            ),
          ],
        );
      },
    ),
  );
}

/// Was im Ordnerblatt gewählt wurde.
class FolderPick {
  const FolderPick(this.folder, {this.count});

  /// null: alle Karten (nur beim Filtern), [LibraryFilter.noFolder]: ohne
  /// Ordner, sonst die Nummer des Ordners.
  final int? folder;

  /// Beim Verschieben eines Eintrags mit mehreren Exemplaren: wie viele.
  final int? count;

  /// Das Ziel beim Verschieben: die Nummer des Ordners, null für keinen.
  int? get target => folder == LibraryFilter.noFolder ? null : folder;
}

/// Das Ordnerblatt: dieselbe Liste beim Filtern der Bibliothek und beim
/// Verschieben von Karten. Hier legt man Ordner auch an, benennt sie um und
/// löscht sie.
///
/// Mit [filter] steht „Alle Karten“ dabei, und ein neuer Ordner wird nur
/// angelegt. Ohne [filter] wählt man ein Ziel: Ein neuer Ordner ist es
/// sofort. [current] ist angehakt. [copies] ist die Stückzahl des Eintrags,
/// der verschoben wird; bei mehr als einem Exemplar wählt man, wie viele.
/// [game]: siehe [LibraryFolders.game].
Future<FolderPick?> pickFolder(
  BuildContext context, {
  required ScanSession library,
  bool filter = false,
  int? current,
  int? copies,
  String? hint,
  Game? game,
}) =>
    pickFolderIn(context,
        book: LibraryFolders(library, game: game), filter: filter, current: current, copies: copies, hint: hint);

/// Dasselbe Blatt für einen beliebigen Bereich mit Ordnern, siehe
/// [pickFolder].
Future<FolderPick?> pickFolderIn(
  BuildContext context, {
  required FolderBook book,
  bool filter = false,
  int? current,
  int? copies,
  String? hint,
}) =>
    showModalBottomSheet<FolderPick>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) => _FolderSheet(book: book, filter: filter, current: current, copies: copies, hint: hint),
    );

class _FolderSheet extends StatefulWidget {
  const _FolderSheet({
    required this.book,
    required this.filter,
    required this.current,
    required this.copies,
    required this.hint,
  });

  final FolderBook book;
  final bool filter;
  final int? current;
  final int? copies;
  final String? hint;

  @override
  State<_FolderSheet> createState() => _FolderSheetState();
}

class _FolderSheetState extends State<_FolderSheet> {
  late int _count = widget.copies ?? 1;

  FolderBook get _book => widget.book;

  void _pick(int? folder) =>
      Navigator.pop(context, FolderPick(folder, count: (widget.copies ?? 1) > 1 ? _count : null));

  Future<void> _create() async {
    final name = await _askName(context, _book, title: tr('Neuer Ordner', 'New folder'));
    if (name == null || !mounted) return;
    final folder = _book.add(name);
    // Beim Verschieben ist der neue Ordner gleich das Ziel.
    if (folder != null && !widget.filter) _pick(folder);
  }

  Future<void> _rename((int, String) folder) async {
    final name = await _askName(context, _book,
        title: tr('Ordner umbenennen', 'Rename folder'), initial: folder.$2, own: folder.$1);
    if (name != null) _book.rename(folder.$1, name);
  }

  Future<void> _delete((int, String) folder) async {
    // Ein leerer Ordner verschwindet ohne Rückfrage.
    final question = _book.deleteQuestion(folder.$1);
    if (question != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Ordner löschen?', 'Delete folder?')),
          content: Text(question),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(
              style: destructiveButton(context),
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Löschen', 'Delete')),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    _book.delete(folder.$1);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return ListenableBuilder(
      listenable: _book.changes,
      builder: (context, _) {
        final folders = _book.folders;
        final copies = widget.copies ?? 1;
        Widget check(bool on) =>
            on ? Icon(Icons.check, size: 20, color: s.primary) : const SizedBox(width: 20);

        return SheetBody(
          title: widget.filter ? tr('Ordner', 'Folders') : tr('In Ordner legen', 'Move to folder'),
          children: [
            if (widget.hint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: Text(widget.hint!, style: theme.textTheme.bodySmall),
              ),
            if (copies > 1)
              Group(
                children: [
                  GroupStepper(
                    label: tr('Stückzahl', 'Quantity'),
                    value: _count,
                    max: copies,
                    onChanged: (v) => setState(() => _count = v),
                  ),
                ],
              ),
            Group(
              children: [
                if (widget.filter)
                  GroupRow(
                    key: const ValueKey('ordner-alle'), // l10n-ok
                    leading: Icon(_book.allIcon, size: 22),
                    title: _book.allLabel,
                    subtitle: _book.summary(null),
                    trailing: check(widget.current == null),
                    onTap: () => _pick(null),
                  ),
                // Ohne einen Ordner zeigte „Ohne Ordner“ als Filter dieselben
                // Karten wie „Alle“: eine Wahl, die keine ist. Als Ziel und
                // solange sie gewählt ist, bleibt die Zeile.
                if (!widget.filter || folders.isNotEmpty || widget.current == LibraryFilter.noFolder)
                  GroupRow(
                    key: const ValueKey('ordner-ohne'), // l10n-ok
                    leading: const Icon(Icons.folder_off_outlined, size: 22),
                    title: tr('Ohne Ordner', 'No folder'),
                    subtitle: _book.summary(LibraryFilter.noFolder),
                    trailing: check(widget.current == LibraryFilter.noFolder),
                    onTap: () => _pick(LibraryFilter.noFolder),
                  ),
              ],
            ),
            if (folders.isNotEmpty)
              Group(
                children: [
                  for (final f in folders)
                    GroupRow(
                      key: ValueKey('ordner-${f.$1}'),
                      leading: const Icon(Icons.folder_outlined, size: 22),
                      title: f.$2,
                      subtitle: _book.summary(f.$1),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.current == f.$1) check(true),
                          PopupMenuButton<String>(
                            tooltip: tr('Ordner bearbeiten', 'Edit folder'),
                            icon: Icon(Icons.more_horiz, color: s.onSurfaceVariant),
                            onSelected: (v) => v == 'rename' ? _rename(f) : _delete(f),
                            itemBuilder: (context) => [
                              menuEntry('rename', Icons.edit_outlined, tr('Umbenennen', 'Rename')),
                              menuEntry('delete', Icons.delete_outline, tr('Löschen', 'Delete'), destructive: true),
                            ],
                          ),
                        ],
                      ),
                      onTap: () => _pick(f.$1),
                    ),
                ],
              ),
            Group(
              footer: folders.isEmpty ? _book.explanation : null,
              children: [
                GroupRow(
                  key: const ValueKey('ordner-neu'),
                  leading: Icon(Icons.create_new_folder_outlined, size: 22, color: s.primary),
                  title: tr('Neuer Ordner', 'New folder'),
                  action: true,
                  onTap: _create,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
