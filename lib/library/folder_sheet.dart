import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../scan/scan_session.dart';
import 'library_filter.dart';

/// Stückzahl und Wert in einer Zeile: „120 Karten · 310,00 €“, ohne Karten
/// [empty] (Vorgabe „Leer“).
String cardsSummary(Iterable<SessionEntry> entries, {String? empty}) {
  final qty = entries.fold<int>(0, (n, e) => n + e.quantity);
  if (qty == 0) return empty ?? tr('Leer', 'Empty');
  return '${tr('$qty ${qty == 1 ? 'Karte' : 'Karten'}', qty == 1 ? '1 card' : '$qty cards')}'
      ' · ${formatEuro(ScanSession.valueOf(entries))}';
}

/// Fragt nach dem Namen eines Ordners. [own] ist der Ordner, der gerade
/// umbenannt wird: Sein eigener Name gilt nicht als vergeben.
Future<String?> askFolderName(
  BuildContext context,
  ScanSession library, {
  required String title,
  String initial = '',
  LibraryFolder? own,
}) {
  final name = TextEditingController(text: initial);
  bool taken(String text) {
    final key = text.trim().toLowerCase();
    return library.folders.any((f) => f.id != own?.id && f.name.toLowerCase() == key);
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
            controller: name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: tr('Name des Ordners', 'Folder name'),
              hintText: tr('Kiste 1', 'Box 1'),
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
Future<FolderPick?> pickFolder(
  BuildContext context, {
  required ScanSession library,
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
      builder: (context) => _FolderSheet(library: library, filter: filter, current: current, copies: copies, hint: hint),
    );

class _FolderSheet extends StatefulWidget {
  const _FolderSheet({
    required this.library,
    required this.filter,
    required this.current,
    required this.copies,
    required this.hint,
  });

  final ScanSession library;
  final bool filter;
  final int? current;
  final int? copies;
  final String? hint;

  @override
  State<_FolderSheet> createState() => _FolderSheetState();
}

class _FolderSheetState extends State<_FolderSheet> {
  late int _count = widget.copies ?? 1;

  ScanSession get _lib => widget.library;

  void _pick(int? folder) =>
      Navigator.pop(context, FolderPick(folder, count: (widget.copies ?? 1) > 1 ? _count : null));

  Future<String?> _askName({required String title, String initial = '', LibraryFolder? own}) =>
      askFolderName(context, _lib, title: title, initial: initial, own: own);

  Future<void> _create() async {
    final name = await _askName(title: tr('Neuer Ordner', 'New folder'));
    if (name == null || !mounted) return;
    final folder = _lib.addFolder(name);
    // Beim Verschieben ist der neue Ordner gleich das Ziel.
    if (folder != null && !widget.filter) _pick(folder.id);
  }

  Future<void> _rename(LibraryFolder folder) async {
    final name = await _askName(title: tr('Ordner umbenennen', 'Rename folder'), initial: folder.name, own: folder);
    if (name != null) _lib.renameFolder(folder, name);
  }

  Future<void> _delete(LibraryFolder folder) async {
    final cards = _lib.entries.where((e) => e.folderId == folder.id).fold<int>(0, (n, e) => n + e.quantity);
    // Ein leerer Ordner verschwindet ohne Rückfrage.
    if (cards > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Ordner löschen?', 'Delete folder?')),
          content: Text(tr(
            '„${folder.name}“ wird gelöscht. ${cards == 1 ? 'Die Karte darin bleibt' : 'Die $cards Karten darin bleiben'} '
                'in der Bibliothek, danach ohne Ordner.',
            '“${folder.name}” will be deleted. ${cards == 1 ? 'The card in it stays' : 'The $cards cards in it stay'} '
                'in the library, without a folder.',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Löschen', 'Delete'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    _lib.deleteFolder(folder);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return ListenableBuilder(
      listenable: _lib,
      builder: (context, _) {
        final entries = _lib.entries;
        final folders = _lib.folders;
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
                    leading: const Icon(Icons.style_outlined, size: 22),
                    title: tr('Alle Karten', 'All cards'),
                    subtitle: cardsSummary(entries),
                    trailing: check(widget.current == null),
                    onTap: () => _pick(null),
                  ),
                GroupRow(
                  key: const ValueKey('ordner-ohne'), // l10n-ok
                  leading: const Icon(Icons.folder_off_outlined, size: 22),
                  title: tr('Ohne Ordner', 'No folder'),
                  subtitle: cardsSummary(entries.where((e) => e.folderId == null)),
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
                      key: ValueKey('ordner-${f.id}'),
                      leading: const Icon(Icons.folder_outlined, size: 22),
                      title: f.name,
                      subtitle: cardsSummary(entries.where((e) => e.folderId == f.id)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.current == f.id) check(true),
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
                      onTap: () => _pick(f.id),
                    ),
                ],
              ),
            Group(
              footer: folders.isEmpty
                  ? tr(
                      'Ein Ordner ist der Ort, an dem Karten liegen, etwa eine Kiste oder eine Mappe.',
                      'A folder is the place where you keep cards, such as a box or a binder.',
                    )
                  : null,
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
