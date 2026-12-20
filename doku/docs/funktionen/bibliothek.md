# Bibliothek

Die Bibliothek ist der Bestand an Karten, die der Nutzer besitzt. Den Zustand hält `ScanSession` in [`scan_session.dart`](../referenz/code/scan.md#scan-session-dart). Die Klasse liegt im Ordner `scan`, weil sie als Liste der gescannten Karten begonnen hat. Die Oberfläche steht in `lib/library`, der Einstieg ist [`LibraryScreen`](../referenz/code/library.md#library-screen-dart).

## Einträge

Ein Eintrag (`SessionEntry`) ist eine Version einer Karte mit einer Stückzahl und ihren Angaben. Er entspricht einer Zeile der Tabelle [`library`](../referenz/datenbankschema.md#library).

| Angabe | Bedeutung |
| --- | --- |
| Karte und Version | Verweis auf die Kartendaten, bei Cardmarket-Zuordnung auch die Produktnummer. |
| Stückzahl | Wie viele Exemplare dieser Version mit denselben Angaben vorhanden sind. |
| Zustand | Nach der Skala von Cardmarket (`cardConditions`). |
| Sprache | Sprache der Karte, nicht der Oberfläche. |
| Foil | Bei Magic. `isFoil` gilt auch für Drucke, die es nur als Foil gibt (`foilOnly`). |
| Seltenheit | Bei Yu-Gi-Oh je Exemplar pflegbar (`setRarity`, `splitRarity`). |
| Kaufpreis | Frei eintragbar, Grundlage für Gewinn und Verlust im [Wertverlauf](wert.md). |
| Ordner | Höchstens einer (`LibraryFolder`). |
| Proxy | Platzhalter ohne Wert, siehe unten. |

### Gleiche Karten zusammenführen

`ScanSession.add` legt nicht blind eine neue Zeile an. Gibt es dieselbe Version mit denselben Angaben schon, steigt deren Stückzahl. Treffen zwei Zeilen mit unterschiedlichem Kaufpreis zusammen, mittelt `_absorb` den Preis über die Stückzahlen.

Dieselbe Karte in mehreren Versionen zeigt die Liste unter einem Eintrag. Die Versionen bleiben einzeln gespeichert.

### Version wechseln

`chooseVersion` ersetzt die Version eines Eintrags und merkt sich die Wahl für spätere Scans derselben Karte ([Übernehmen und Ziel](../scan/uebernehmen.md)). Einträge, die ohne Rückfrage unsicher übernommen wurden, tragen `version_open` und zeigen „Version prüfen“, bis eine Version bestätigt ist.

### Proxys

`markProxy` kennzeichnet Exemplare als Proxy. Ein Proxy

- hat keinen Wert und zählt in keiner Summe mit,
- lässt sich nicht zum Verkauf vormerken,
- gilt im Deck als vorhanden,
- wird beim Teilen einer Sammlung nie mitgegeben.

## Ordner

Ordner gliedern die Bibliothek (`LibraryFolder`, Tabelle [`folders`](../referenz/datenbankschema.md#folders), Oberfläche in [`folder_sheet.dart`](../referenz/code/library.md#folder-sheet-dart)). `moveToFolder` und `moveCopies` verschieben ganze Einträge oder einzelne Exemplare. `moveToFolder` schreibt dabei ein Protokoll, mit dem `undoMove` den Zug zurücknimmt. Gingen am Ziel Exemplare mit verschiedenen Kaufpreisen ineinander auf, kommen die Ordner zurück, die getrennten Preise nicht: Es bleibt der Schnitt.

`deleteFolder` löscht nur den Ordner. Seine Karten bleiben in der Bibliothek und stehen danach in keinem Ordner.

## Ansicht, Sortierung und Filter

| Thema | Umsetzung |
| --- | --- |
| Liste oder Album | Schalter, gespeichert unter `library_album` in `meta`. |
| Sortierung | `AppSettings.librarySorts`: `neu` (Neueste zuerst, Vorgabe), `name`, `wert` (Wertvollste zuerst). Gespeichert unter `library_sort`. |
| Filter | `LibraryFilter` in [`library_filter.dart`](../referenz/code/library.md#library-filter-dart): Spiel, Ordner, Wert, Set, Seltenheit, Zustand, Sprache und die Eigenschaften der Karte. |

Die Eigenschaften der Karte beschreibt `CardProperty` in [`card_properties.dart`](../referenz/code/library.md#card-properties-dart), etwa den Kartentyp von Magic oder das Attribut von Yu-Gi-Oh. Eine Karte kann mehrere Werte einer Eigenschaft tragen oder keinen. Die Werte kommen aus den Kartendaten (Tabellen `mtg_props` und `ygo_props`) und sind je Spiel getrennt. Eigenschaften mit vielen Werten, etwa Untertyp oder Archetyp, öffnen ein eigenes Blatt mit Suche, statt alle Werte als Chips zu zeigen ([`filter_sheet.dart`](../referenz/code/library.md#filter-sheet-dart), [`property_sheets.dart`](../referenz/code/library.md#property-sheets-dart)).

## Mehrere Einträge auf einmal

Langes Drücken auf einen Eintrag startet die Mehrfachauswahl ([`selection_sheet.dart`](../referenz/code/library.md#selection-sheet-dart)). `ScanSession.changeAll` wendet eine Änderung auf alle gewählten Einträge an. `bulk` führt mehrere Änderungen in einer Transaktion aus: Entweder gelingen alle, oder die Datenbank bleibt beim alten Stand und die Liste wird daraus neu gelesen.

Bevor Karten die Bibliothek verlassen, fragt die App nach (`confirmRemoval`), im Kartenblatt wie in der Mehrfachauswahl mit derselben Rückfrage.

## Kartenblatt

Tippen auf einen Eintrag öffnet das Blatt der Karte (`LibraryCardSheet` in [`card_sheet.dart`](../referenz/code/library.md#card-sheet-dart)): oben Bild und Kartentext ([`CardTextView`](../referenz/code/library.md#card-text-view-dart)), darunter jedes Exemplar mit Stückzahl, Druck, Seltenheit, Ordner, Zustand, Sprache, Proxy und Kaufpreis. Von dort lässt sich die Version wechseln (`_switchVersion`, mit allen Versionen der Karte) oder eine weitere Version hinzufügen (`_addVersion`).

Dasselbe Blatt öffnet auch ein Deck für die Exemplare, die in ihm stecken. Beide Seiten bearbeiten dasselbe Exemplar der Bibliothek und zeigen deshalb immer dasselbe.

Führt Cardmarket eine Yu-Gi-Oh-Karte im Set in mehreren Versionen, zeigt das Blatt die Zeile „Cardmarket-Version“ ([`price_version_sheet.dart`](../referenz/code/library.md#price-version-sheet-dart), Hintergrund unter [Cardmarket-Reiter](cardmarket.md#seltenheit-lernen)).

## Import und Export

Die Blätter „Importieren“ und „Exportieren“ stehen in [`import_export.dart`](../referenz/code/library.md#import-export-dart). Exportiert wird, was gerade zu sehen ist, also die Bibliothek mit dem gesetzten Filter. Proxys gehen nicht mit hinaus, das Blatt nennt ihre Zahl.

| Richtung | Weg | Form |
| --- | --- | --- |
| Import | getippte oder eingefügte Liste | Text |
| Import | CSV-Datei aus einer anderen App | ManaBox, Dragon Shield, Delver Lens oder eine andere Tabelle |
| Import | geteilte Sammlung aus Deckfux | [Sammlung teilen](teilen.md) |
| Export | Text in die Zwischenablage | `name`, `code` oder `cardmarket` |
| Export | CSV-Datei | ManaBox (nur wenn Magic-Karten dabei sind) oder Dragon Shield |

### Als Text

`ScanSession.asText` schreibt eine Karte je Zeile, mit Anzahl und englischem Namen.

| `style` | Zusatz in der Zeile |
| --- | --- |
| `name` | keiner |
| `code` | Kürzel des Sets |
| `cardmarket` | Name des Sets, wie ihn die Decklisten-Funktion von Cardmarket erwartet |

In die andere Richtung zerlegt `parseTextWithSets` eine Liste in Anzahl, Name und Klammer. Gelesen werden Zeilen wie `4 Name`, `4x Name`, `Name` und `SB: 2 Name`. Was am Ende in Klammern steht, gilt als Set, als Kürzel oder ausgeschrieben.

### Als Tabelle

[`csv_exchange.dart`](../referenz/code/library.md#csv-exchange-dart) liest CSV-Dateien nach den Namen der Spalten in der Kopfzeile, nicht nach ihrer Reihenfolge. Ein Leser passt so auf alle drei Apps und auf Tabellen aus anderer Quelle. Woher die Spaltennamen und Werte belegt sind, steht im Kommentar am Kopf der Datei.

| Schritt | Stelle | Regel |
| --- | --- | --- |
| Zerlegen | `CsvTable.parse` | Das Trennzeichen nennt die Datei selbst (`sep=,`), sonst entscheidet die Kopfzeile zwischen Komma, Semikolon und Tabulator. |
| Lesen | `CsvFile.read` | Ohne Spalte für die Karte in der Kopfzeile bricht der Import mit einer `FormatException` ab. |
| Spiel | `CsvFile.game`, `_gameOf` | ManaBox und Delver Lens kennen nur Magic, sonst verrät es ein Druckcode. Steht es nicht fest und sind beide Spiele gewählt, fragt die App einmal. |
| Zustand | `_condition` | Umgerechnet in die Stufen von Cardmarket. |
| Version finden | `matchCsvCard` | Erst Set-Kürzel und Nummer, dann das Kürzel, dann der Name des Sets. Nennt die Datei kein Set, wird eine Version vorbelegt und bleibt offen. |
| Übernehmen | `CsvTransfer.import` | Am Ende steht eine Übersicht, die Meldung bietet „Rückgängig“ an. Wird vorher abgebrochen, ist nichts übernommen. |

Nennt eine Datei nur die Kennung des Drucks, kommen Name, Set und Nummer aus den Kartendaten auf dem Gerät, sonst von Scryfall (`_named`).

### Nachträgliche Zuordnung bei Yu-Gi-Oh

Yu-Gi-Oh-Einträge, die ohne Cardmarket-Produkt übernommen wurden, bekommen es nachträglich, sobald der Katalog die Karte im Set kennt (`mapMissingProducts`).

## Wert

Der Wert eines Eintrags ergibt sich aus Stückzahl und Preis der Version in der gewählten Preisart (`SessionEntry.unitValue`, `worth`, Regeln unter [Preise](../daten/preise.md)). Die Summe im Kopf der Bibliothek öffnet den [Wertverlauf](wert.md).

## Tests

`test/scan_session_test.dart`, `test/library_folders_test.dart`, `test/proxy_test.dart`, `test/csv_exchange_test.dart`, `test/csv_import_screen_test.dart`, `test/library_filter_screen_test.dart`.
