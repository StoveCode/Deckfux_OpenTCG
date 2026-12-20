# Übernehmen und Ziel

Steht das Ergebnis fest, entscheidet `ScanScreen._present` in [`scan_screen.dart`](../referenz/code/scan.md#scan-screen-dart), was damit geschieht: sofort übernehmen, nachfragen oder nur zeigen. Wohin die Karte kommt, legt das Scan-Ziel fest ([`scan_target.dart`](../referenz/code/scan.md#scan-target-dart)).

## Drei Schalter

| Schalter in der App | Schlüssel in `meta` | Vorgabe | Wirkung |
| --- | --- | --- | --- |
| Sofort übernehmen | `scan_automatik` | an | Sicher erkannte Karten kommen ohne Rückfrage in die Bibliothek. |
| Keine Rückfragen | `scan_keine_rueckfragen` | aus | Auch unsichere Karten werden übernommen, mit der wahrscheinlichsten Version. Gilt nur zusammen mit „Sofort übernehmen“. |
| Nur scannen | `scan_nur_scannen` | aus | Nichts kommt in die Bibliothek. Der Scan zeigt die Karte nur, oder trägt sie in ein Deck ein, wenn eines das Ziel ist. |

## Entscheidung

```mermaid
flowchart TB
    R["ScanResult"] --> A{"Sofort übernehmen<br/>und Keine Rückfragen<br/>und nicht sicher?"}
    A -- "ja" --> A1["wahrscheinlichste Version übernehmen,<br/>Eintrag bleibt „Version prüfen“"]
    A -- "nein" --> B{"sicher?"}
    B -- "ja, und Sofort übernehmen" --> B1["übernehmen ohne Rückfrage"]
    B -- "ja, und Nur scannen ohne Deck" --> B2["nur zeigen"]
    B -- "sonst" --> C["Rückfrage: ResultSheet"]
    C -- "Version gewählt" --> C1["übernehmen, Wahl merken"]
    C -- "Von Hand suchen" --> C2["ManualSearchScreen"]
    C -- "verworfen" --> C3["Karte darf sofort<br/>neu gelesen werden"]
```

### Die wahrscheinlichste Version

Bei „Keine Rückfragen“ und beim Vorwählen in der Rückfrage gilt dieselbe Reihenfolge:

1. die Version, die der Nutzer für diese Karte zuletzt gewählt hat (`ScanSession.remembered`, gespeichert unter `version|…` in `meta`),
2. sonst die, für die Motiv oder Druckcode sprechen (`preselect`, `firstFits`),
3. sonst die erste der Liste.

Eine ohne Rückfrage übernommene unsichere Karte wird nicht als Wahl gemerkt. Ihr Eintrag trägt `version_open` und zeigt in der Bibliothek „Version prüfen“. Die übrigen Versionen bleiben als `alternatives_json` am Eintrag, damit sich die Version später mit einem Tippen wechseln lässt. Im Kamerabild blitzt der Rahmen dann in Bernstein statt in Grün auf (`unsureFrameColor`).

### Die Rückfrage

[`ResultSheet`](../referenz/code/scan.md#result-sheet-dart) zeigt die Vorschläge mit Bild, Name, Version und Preis. Bei einer deutschen Magic-Karte mit mehreren Drucken stehen die Drucke vorn, die es laut den Daten auf Deutsch gibt, die übrigen sind eingeklappt (`germanFirst`). Eingeklappt und nicht gestrichen, weil die deutschen Daten nicht jeden Druck kennen.

Von der Rückfrage aus führt ein Knopf zur Produktseite bei Cardmarket und einer zur Suche von Hand.

### Nach dem Übernehmen

Zwei weitere Fragen können folgen, beide abschaltbar und in den Vorgaben aus:

- **Foil abfragen** (Magic): Gibt es den Druck normal und als Foil, fragt die App, welches das Exemplar ist. Einen Druck, den es nur als Foil gibt, trägt die Bibliothek von selbst so ein.
- **Seltenheit abfragen** (Yu-Gi-Oh, Schlüssel `ygo_ask_version`): Die App fragt nach der Seltenheit des Exemplars, zuerst die, in denen es den Druck gibt. Gibt es die Karte im Set nur in einer Seltenheit, steht sie schon fest.

Danach zeigt `AddedBanner` Bild, Name, Version und Preis der Karte. In der Fußzeile lässt sich die Stückzahl der eben gescannten Karte ändern.

## Dieselbe Karte nicht doppelt

- **Unterdrücken.** Die eben behandelte Karte zählt nicht erneut, solange sie im Rahmen liegt. Ein Hinweis sagt, warum nichts geschieht. Erst wenn der Rahmen eine Weile leer war, zählt dieselbe Karte wieder. Wer zwei Exemplare hat, nimmt die Karte kurz weg oder erhöht die Stückzahl in der Fußzeile.
- **Verworfen.** Verwirft der Nutzer die Rückfrage, darf dieselbe Karte sofort neu gelesen werden, ohne dass sie erst aus dem Rahmen muss.
- **Nach dem Foto.** Karten, die eben mit dem Foto „Mehrere Karten“ übernommen wurden und noch unter der Kamera liegen, übernimmt der Einzelscan nicht ein zweites Mal (`_photoCards`, `_photoUntil`).

## Wohin die Karte kommt

`ScanTarget` beschreibt das Ziel. Die Auswahl öffnet sich über die Anzeige im Kamerabild (`TargetPill`, `pickScanTarget`). Ordner und Decks lassen sich dort auch gleich anlegen.

| Ziel | Was geschieht |
| --- | --- |
| Bibliothek | Die Karte kommt in die Bibliothek. |
| Ordner | Die Karte kommt in die Bibliothek und liegt dort in diesem Ordner. |
| Deck | Die Karte kommt in die Bibliothek **und** wird im Deck eingetragen. |

Der Grundsatz steht am Kopf von `ScanTarget`: Jede gescannte Karte kommt in die Bibliothek. Man hält sie in der Hand, also besitzt man sie.

### In ein Deck scannen: erst füllen

`ScanIntoDeck` regelt, was im Deck geschieht:

```mermaid
flowchart LR
    K["gescannte Karte"] --> F{"Fehlt dem Deck noch<br/>ein Exemplar dieser Karte?"}
    F -- "ja" --> D["Der Scan deckt die fehlende Karte.<br/>Die Liste bleibt, wie sie ist."]
    F -- "nein" --> N["Die Karte kommt als weiteres Exemplar<br/>in den gewählten Bereich."]
```

So lässt sich ein Deck, dessen Liste schon steht, Karte für Karte abhaken, ohne dass sich etwas verdoppelt. Als fehlend zählt, was das Deck selbst als fehlend zeigt: jede Zeile dieser Karte, gleich in welchem Bereich und in welcher Version (`scanCovers`).

Neben dem Ziel steht ein Umschalter für den Bereich (`ZoneSwitch`): links das Hauptdeck, rechts Side Deck oder Sideboard. Bei Yu-Gi-Oh entscheidet die Karte selbst zwischen Main und Extra Deck.

### Nur scannen

Mit „Nur scannen“ kommt nichts in die Bibliothek (`ScanOnlyIntoDeck`):

- **Ohne Deck als Ziel** zeigt der Scan die Karte nur: Bild, Namen, Druck, Preise und Kartentext ([`scanned_card_sheet.dart`](../referenz/code/scan.md#scanned-card-sheet-dart)). Von dort lässt sie sich doch noch ablegen.
- **Mit einem Deck als Ziel** kommt die Karte dort als weiteres Exemplar dazu. Die Regel „erst füllen“ gilt hier nicht: Ohne Exemplar in der Bibliothek gibt es nichts abzuhaken, der Scan schreibt die Liste.

## In die Bibliothek

`ScanSession.add` legt den Eintrag an. Liegt dieselbe Version mit denselben Angaben schon in der Bibliothek, erhöht sich die Stückzahl des vorhandenen Eintrags ([Bibliothek](../funktionen/bibliothek.md#eintrage)). Jede Änderung löst `notifyListeners()` aus, worauf die Bibliothek neu zeichnet und der Wertverlauf den Stand von heute festhält.
