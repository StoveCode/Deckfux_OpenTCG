# Sammlung teilen

Eine Sammlung lässt sich als Datei weitergeben, ganz oder in Teilen. Es gibt dafür keinen Server: Die Datei geht über das, was das Handy zum Teilen anbietet, etwa einen Messenger oder Mail. Der Code liegt in `lib/share`.

## Die Datei

`SharedCollection.toHtml` in [`collection_share.dart`](../referenz/code/share.md#collection-share-dart) erzeugt **eine Webseite, die zugleich die Daten trägt**.

```mermaid
flowchart LR
    Lib["Bibliothek<br/>Auswahl nach Spiel und Ordner"] --> HTML["HTML-Datei"]
    subgraph HTML_Inhalt["Inhalt der Datei"]
        direction TB
        L["feste Liste der Karten<br/>(ohne Skript sichtbar)"]
        D["Daten als JSON<br/>(für Deckfux)"]
        T["Vorschaubilder als Base64"]
        S["Skript: Suche, Filter,<br/>Auswahl, Liste kopieren"]
    end
    HTML --> B["Browser des Empfängers"]
    HTML --> A["Deckfux des Empfängers<br/>SharedCollection.parse"]
```

Warum so:

- **Jeder kann sie öffnen.** Der Empfänger braucht die App nicht. Im Browser kann er suchen, nach Spiel filtern, Karten auswählen und die Auswahl als Liste kopieren.
- **Sie funktioniert auch ohne Skript.** Die Liste steht fest in der Seite (`_staticList`), weil die Dateivorschau von iPhone und Android keine Skripte ausführt.
- **Sie funktioniert auch ohne Netz.** Die Vorschaubilder stehen als Base64 in der Datei, weil die Dateivorschau nichts aus dem Netz lädt. [`ShareThumbs`](../referenz/code/share.md#share-thumbs-dart) erzeugt sie in einem Isolate.
- **Deckfux kann sie einlesen.** `SharedCollection.parse` liest die Webseite oder die Daten allein.

Das Format trägt eine Nummer (`SharedCollection.version`, derzeit 1). Sie wird nur erhöht, wenn eine ältere App die Datei nicht mehr richtig lesen könnte, denn die App weist jede höhere Nummer ab. Ein Feld, das nur dazukommt, braucht keine neue Nummer.

## Was in der Datei steht und was nicht

| Enthalten | Nicht enthalten |
| --- | --- |
| Version der Karte, Stückzahl, Zustand, Sprache, Foil | Kaufpreise |
| Seltenheit des Exemplars bei Yu-Gi-Oh (seit 1.24.0) | Proxys |
| Hinweis „Version ungeprüft“ | Decks, Handel, Alarme |
| Name des Teilenden und der Teil der Sammlung | |

Was geteilt wird, bestimmt `ShareChoice` in [`share_sheet.dart`](../referenz/code/share.md#share-sheet-dart): ein Spiel oder alle, bestimmte Ordner oder alle. Proxys gehören nie dazu. Die Datei nennt den Teil (`part`, etwa „Magic · Tauschordner“), damit der Empfänger sieht, dass es ein Ausschnitt ist.

## Empfangen

Eine Datei erreicht die App über „Öffnen mit“ ([`incoming_file.dart`](../referenz/code/share.md#incoming-file-dart), Kanal unter [Plattform](../architektur/plattform.md)) oder über das Blatt „Importieren“ der Bibliothek.

[`SharedStore`](../referenz/code/share.md#shared-store-dart) hält die Sammlungen anderer in der Tabelle [`shared_collections`](../referenz/datenbankschema.md#shared_collections), getrennt von der eigenen Bibliothek. Hat derselbe Mensch denselben Teil schon einmal geteilt, ersetzt die neue Fassung die alte. Zwei verschiedene Teile stehen nebeneinander.

Die Ansicht ([`shared_screens.dart`](../referenz/code/share.md#shared-screens-dart)) bietet Suche, Filter, Auswahl mit Summe in der gewählten Preisart und das Kopieren der Auswahl als Liste (`selectionText`, eine Karte je Zeile mit Set in Klammern).

## In die eigene Bibliothek übernehmen

Seit 1.24.0 lassen sich Karten einer geteilten Sammlung übernehmen, gedacht für gemeinsames Scannen ([`shared_import.dart`](../referenz/code/share.md#shared-import-dart)).

Wer mitscannt, teilt seine Sammlung mehr als einmal. Deshalb merkt sich die App je Mensch und Teil, was zuletzt übernommen wurde (`SharedImport`, Tabelle [`shared_imports`](../referenz/datenbankschema.md#shared_imports)), und `SharedImportPlan` rechnet daraus:

| Größe | Bedeutung |
| --- | --- |
| `fresh` | Was seit dem letzten Übernehmen dazugekommen ist. |
| `gone` | Karten des letzten Stands, die so nicht mehr in der Datei stehen. Aus der eigenen Bibliothek nimmt sie niemand heraus, das Blatt nennt nur ihre Zahl. |
| `hidden` | Karten abgewählter Spiele. Sie bleiben draußen, sonst lägen sie unsichtbar in der Bibliothek. |

Dasselbe Exemplar wird über Version, Zustand, Sprache, Foil und Seltenheit wiedererkannt (`SharedEntry.key`). Weil Cardmarket-Produkt und Seltenheit oft erst nach dem Scan dazukommen, kennt jeder Eintrag auch seine früheren Schlüssel (`earlierKeys`).

Ablauf:

1. `showSharedImport` zeigt die Sicherheitsabfrage: was dazukommt, wohin, und ob von diesem Menschen schon etwas übernommen wurde.
2. Erst der Knopf mit der Kartenzahl ruft `importShared`. Gleiche Karten zählt die Bibliothek zusammen. Preise kommen aus den eigenen Preisdaten, nicht aus der Datei.
3. Die Meldung danach bietet „Rückgängig“ an. `undoSharedImport` nimmt genau die Karten wieder heraus, die dazukamen.

Das Gemerkte bleibt, auch wenn die Sammlung vom Gerät entfernt und die Datei später neu geöffnet wird. So warnt die App, bevor dieselben Karten doppelt in der Bibliothek liegen.

## Tests

`test/share_selection_test.dart`, `test/share_english_test.dart`, `test/shared_import_test.dart`.
