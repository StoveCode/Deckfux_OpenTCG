# Deckfux · Technische Dokumentation

Deckfux ist eine Flutter-App für Android und iPhone, mit der man Magic- und Yu-Gi-Oh-Karten scannt, sammelt, in Decks einplant und ihren Handel protokolliert. Diese Dokumentation beschreibt, wie die App gebaut ist: Aufbau, Daten, die Logik des Scans, die einzelnen Funktionen und der Weg von der Änderung bis zur Veröffentlichung.

!!! info "Stand und Belege"
    Die von Hand geschriebenen Seiten beschreiben den Stand von Version **1.35.0**. Jede Aussage nennt die Datei, aus der sie stammt. Die Seiten unter [Referenz](referenz/index.md) entstehen bei jedem Bau der Dokumentation neu aus dem Quelltext und gelten deshalb immer für den Stand, aus dem gebaut wurde.

## Die App in einem Bild

```mermaid
flowchart LR
    subgraph Gerät["Gerät (Android, iPhone)"]
        direction TB
        UI["Oberfläche<br/>fünf Reiter"]
        Dienste["Dienste<br/>Bibliothek, Decks, Handel, Alarme"]
        Scan["Scan<br/>Kamera, Texterkennung, Bildvergleich"]
        DB[("SQLite<br/>tcg_collector.sqlite")]
        Bilder[("Bildspeicher<br/>auf dem Gerät")]
        UI --> Dienste
        UI --> Scan
        Scan --> Dienste
        Dienste --> DB
        Scan --> DB
        UI --> Bilder
    end
    Scryfall["Scryfall<br/>Magic-Daten und Bilder"]
    YGO["YGOPRODeck<br/>Yu-Gi-Oh-Daten und Bilder"]
    Yaml["yaml-yugi<br/>Yu-Gi-Oh auf Deutsch, Listen"]
    CM["Cardmarket<br/>Preis- und Katalogdateien"]
    CSB["Commander Spellbook<br/>Bracket-Schätzung"]
    GH["GitHub<br/>Bild-Hashes, neue Version"]
    DB <-. "lädt, was fällig ist" .-> Scryfall
    DB <-.-> YGO
    DB <-.-> Yaml
    DB <-.-> CM
    Dienste <-.-> CSB
    DB <-.-> GH
```

Die App hat keinen eigenen Server. Alle Daten des Nutzers liegen in einer SQLite-Datei auf dem Gerät, die Texterkennung läuft auf dem Gerät, und Kartendaten, Preise und Bilder kommen direkt von den öffentlichen Quellen. Welche Adressen die App aufruft, steht vollständig auf der Seite [Netz und Abruflimits](daten/netz.md).

## Wegweiser

<div class="grid cards" markdown>

-   **[Architektur](architektur/index.md)**

    Aufbau des Codes, Start der App, Zustand und Dienste, die Brücke zu Android und iOS, und die tragenden Entscheidungen mit ihren Gründen.

-   **[Daten](daten/index.md)**

    Die Datenbank, alle Datenquellen und wann sie geladen werden, Preise, Abruflimits, Kartenbilder und die Sicherung.

-   **[Scan](scan/index.md)**

    Vom Kamerabild zur Karte: Lesen, Abstimmen über mehrere Bilder, Nachschlagen, Bildvergleich und die Regel, wann ein Ergebnis als sicher gilt.

-   **[Funktionen](funktionen/index.md)**

    Bibliothek, Decks, Handel, Preisalarme, Wertverlauf, Teilen, der Cardmarket-Reiter, der Zähler und die Einstellungen.

-   **[Entwicklung](entwicklung/index.md)**

    Bauen, Tests, Texte in zwei Sprachen, Konventionen im Code, Veröffentlichung und der Betrieb dieser Dokumentation.

-   **[Referenz](referenz/index.md)**

    Aus dem Code erzeugt: jede Datei mit ihren öffentlichen Typen und Funktionen, das Datenbankschema und die verwendeten Pakete. Dazu das Glossar.

</div>

## Eckdaten

| | |
| --- | --- |
| Plattformen | Android (ab der von Flutter vorgegebenen Mindestversion) und iOS ab 15.5 |
| Sprache und Framework | Dart `^3.10.7`, Flutter ab 3.38.4 (`pubspec.yaml`) |
| Paketname im Code | `tcg_collector` (der frühere Arbeitsname; die App heißt überall „Deckfux“) |
| Spiele | Magic: The Gathering und Yu-Gi-Oh, einzeln abwählbar |
| Sprachen der Oberfläche | Deutsch und Englisch |
| Speicherung | SQLite über das Paket `sqlite3`, eine Datei auf dem Gerät |
| Texterkennung | Google ML Kit, auf dem Gerät |
| Lizenz | PolyForm Noncommercial 1.0.0 |
| Repository | [StoveCode/Deckfux_OpenTCG](https://github.com/StoveCode/Deckfux_OpenTCG) |

Die Größe des Codes, die Tabellen der Datenbank und die Liste der Pakete stehen mit aktuellen Zahlen in der [Referenz](referenz/index.md).
