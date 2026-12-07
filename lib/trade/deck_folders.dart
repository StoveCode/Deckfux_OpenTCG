import 'package:flutter/material.dart';

import '../core/language.dart';
import '../library/folder_sheet.dart';
import '../library/library_filter.dart';
import 'trade_store.dart';

/// Die Ordner der Decks für das Ordnerblatt: dieselbe Liste wie in der
/// Bibliothek, nur mit Decks statt Karten.
class DeckFolders implements FolderBook {
  const DeckFolders(this.store);

  final TradeStore store;

  static String decks(int n) => tr(n == 1 ? '1 Deck' : '$n Decks', n == 1 ? '1 deck' : '$n decks');

  @override
  Listenable get changes => store;

  @override
  List<(int, String)> get folders => [for (final f in store.deckFolders) (f.id, f.name)];

  @override
  String summary(int? folder) {
    final all = store.decks;
    final n = switch (folder) {
      null => all.length,
      LibraryFilter.noFolder => all.where((d) => d.folderId == null).length,
      _ => all.where((d) => d.folderId == folder).length,
    };
    return n == 0 ? tr('Leer', 'Empty') : decks(n);
  }

  @override
  String get allLabel => tr('Alle Decks', 'All decks');

  @override
  IconData get allIcon => Icons.layers_outlined;

  @override
  String get nameExample => tr('Turnier', 'Tournament');

  @override
  String get explanation => tr(
        'Ein Ordner fasst Decks zusammen, etwa für ein Turnier oder für Ideen.',
        'A folder groups decks, for example for a tournament or for ideas.',
      );

  @override
  int? add(String name) => store.addDeckFolder(name)?.id;

  @override
  void rename(int folder, String name) {
    if (store.deckFolder(folder) case final f?) store.renameDeckFolder(f, name);
  }

  @override
  String? deleteQuestion(int folder) {
    final name = store.deckFolder(folder)?.name ?? '';
    // Auch Decks eines ausgeblendeten Spiels zählen: Sie verlieren den Ordner.
    final n = store.decksInFolder(folder);
    if (n == 0) return null;
    return tr(
      '„$name“ wird gelöscht. ${n == 1 ? 'Das Deck darin bleibt' : 'Die $n Decks darin bleiben'} erhalten, '
          'danach ohne Ordner.',
      '“$name” will be deleted. ${n == 1 ? 'The deck in it stays' : 'The $n decks in it stay'}, without a folder.',
    );
  }

  @override
  void delete(int folder) {
    if (store.deckFolder(folder) case final f?) store.deleteDeckFolder(f);
  }
}
