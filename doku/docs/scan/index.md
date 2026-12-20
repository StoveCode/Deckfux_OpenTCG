# Scan

Der Scan ist die Kernfunktion der App und ihr größter Teil: [`lib/scan/`](../referenz/code/scan.md) und die Resolver in [`lib/data/`](../referenz/code/data.md). Dieser Abschnitt beschreibt den Weg vom Kamerabild zur Karte in der Bibliothek.

## Der Weg in einem Bild

```mermaid
flowchart TB
    K["Kamerastrom"] --> L["1 · Lesen<br/>Texterkennung in zwei Durchgängen,<br/>Karte im Bild finden, Merkmale herauslesen"]
    L --> A["2 · Abstimmen<br/>Merkmale über mehrere Bilder sammeln,<br/>Lesefehler aussortieren"]
    A --> G{"genug gelesen?"}
    G -- "nein" --> K
    G -- "ja" --> N["3 · Nachschlagen<br/>Merkmale in den Kartendaten suchen"]
    N --> M["4 · Bildvergleich<br/>Motiv im Kamerabild gegen Abbildungen der Treffer"]
    M --> E{"5 · Wie sicher?"}
    E -- "sicher" --> U["6 · Übernehmen<br/>ohne Rückfrage, wenn eingeschaltet"]
    E -- "Auswahl / unsicher" --> R["Rückfrage:<br/>Nutzer wählt die Version"]
    E -- "nicht gefunden" --> S["weiterlesen,<br/>später „Von Hand suchen“"]
    R --> U
```

| Schritt | Seite | Wichtigste Klassen |
| --- | --- | --- |
| 1 | [Lesen](lesen.md) | `TextRecognitionService`, `CardTrack`, `FinePrint`, `PrintCodeBoost`, `SignalParser` |
| 2 | [Abstimmen und Nachschlagen auslösen](abstimmen.md) | `ScanAggregator`, `ScanSnapshot`, `LookupGate` |
| 3 | [Nachschlagen](nachschlagen.md) | `CardLookup`, `MagicResolver`, `YgoResolver` |
| 4 | [Bildvergleich](motiv.md) | `ScanResolve`, `ArtMatcher`, `ArtDecision`, `ArtHash` |
| 5 | [Wann ein Ergebnis sicher ist](sicher.md) | `Confidence`, `ScanResult` |
| 6 | [Übernehmen und Ziel](uebernehmen.md) | `ScanScreen._present`, `ScanTarget`, `ScanSession` |

Dazu kommen zwei Seiten, die quer dazu liegen: [Mehrere Karten](mehrere.md) beschreibt das Foto mit vielen Karten und den Schwenk, [Kamera, Tempo und Akku](kamera.md) alles, was die Kamera selbst betrifft.

## Was die Kamera von einer Karte liest

Der Scan erkennt eine Karte nicht am Bild, sondern am Text. Auf jeder Karte stehen Merkmale an festen Stellen:

| Merkmal | Spiel | Wo auf der Karte | Feld in `FrameReading` |
| --- | --- | --- | --- |
| Titel | beide | oben | `name` |
| Sammlernummer, auch mit Gesamtzahl („53/248“) | Magic | unten links | `collector` |
| Set-Kürzel und Sprachkürzel („DMU • DE“) | Magic | unten links | `setCode`, `langCode` |
| Copyright-Jahr | Magic | unten | `copyrightYear` |
| Kartencode, achtstellig | Yu-Gi-Oh | unten links | `passcode` |
| Druckcode („MAMS-DE028“) | Yu-Gi-Oh | rechts unter dem Bild | `ygoSetCode` |
| Sprache des Kartentexts | beide | Textfeld | `textLang` |

Titel bestimmen die Karte, die kleinen Kennungen bestimmen den Druck. Die Kennungen sind auf der Karte nur gut einen Millimeter hoch. Ein großer Teil des Aufwands im Scan gilt deshalb der kleinen Schrift.

## Grundsätze

- **Ein Bild reicht nicht.** Die Texterkennung verliest sich. Erst mehrere übereinstimmende Bilder machen einen Wert gültig ([Abstimmen](abstimmen.md)).
- **Zwei Belege für „sicher“.** Ohne Rückfrage übernimmt der Scan nur, wenn zwei voneinander unabhängige Belege zu genau einer Version führen ([Wann ein Ergebnis sicher ist](sicher.md)).
- **Der Einzelscan hat Vorrang.** Das Foto mit mehreren Karten nutzt dieselben Bausteine und entscheidet auf demselben Weg (`ScanResolve`), ist aber die Ergänzung und nicht der Kern.
- **Nachvollziehbar.** Jeder Scan schreibt ins Scan-Protokoll, was gelesen wurde, wie lange es dauerte und welchen Weg die Zuordnung nahm (`ScanLog`, `ScanResult.steps`).

## Modi

Der Umschalter im Scan legt fest, welches Spiel gelesen wird: Magic, Yu-Gi-Oh oder „Auto“. Ist in den Einstellungen nur ein Spiel gewählt, gibt es keinen Umschalter (`onlyGame`). Im Modus „Auto“ erkennt `SignalParser` das Spiel an den Merkmalen des Bildes. Steht der Umschalter auf einem Spiel und liegt eine Karte des anderen im Rahmen, bietet der Scan an umzuschalten ([`other_game_sheet.dart`](../referenz/code/scan.md#other-game-sheet-dart)).
