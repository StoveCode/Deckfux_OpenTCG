# Kartendaten

Die Kartendaten beider Spiele liegen in eigenen Tabellen. Sie unterscheiden sich im Aufbau, weil die Quellen und die Spiele sich unterscheiden. Die Spalten stehen im [Datenbankschema](../referenz/datenbankschema.md), das Einlesen in [`card_data.dart`](../referenz/code/data.md#card-data-dart).

## Begriffe

| Begriff | Bedeutung |
| --- | --- |
| Karte | Die Spielkarte unabhängig vom Druck, zum Beispiel „Lightning Bolt“. |
| Druck | Eine bestimmte Ausgabe einer Karte in einem Set, bei Magic mit Sammlernummer, bei Yu-Gi-Oh mit Druckcode. |
| Version | Was die App am Ende unterscheidet und bepreist: bei Magic der Druck, bei Yu-Gi-Oh das Cardmarket-Produkt innerhalb eines Drucks. |
| Suchname | Ein Name in normalisierter Form (`name_norm`), über den die Karte gefunden wird. Die Normalisierung steht in [`text_norm.dart`](../referenz/code/core.md#text-norm-dart). |

Weitere Begriffe stehen im [Glossar](../referenz/glossar.md).

## Magic

```mermaid
erDiagram
    mtg_prints }o--|| KARTE : "oracle_id"
    mtg_names }o--|| KARTE : "Suchname führt zur Karte"
    mtg_prints ||--o| mtg_prints_de : "deutsches Bild zum Druck"
    mtg_prints ||--o| prices : "cardmarket_id = id_product"
    mtg_prints {
        TEXT id PK "Scryfall-Kennung"
        TEXT oracle_id "die Karte"
        TEXT name
        TEXT name_norm
        TEXT set_code
        TEXT collector_number
        INTEGER cardmarket_id
        TEXT rarity
        INTEGER finishes "1 normal, 2 Foil, 3 beides"
    }
    mtg_names {
        TEXT name_norm "deutscher oder Seiten-Name"
        TEXT printed "gedruckter Name"
    }
```

- **`mtg_prints`** enthält jeden englischen Druck aus dem Scryfall-Abzug `default_cards`. `set_code` und `collector_number` sind das, was der Scan unten auf der Karte liest. `cardmarket_id` ist die Produktnummer bei Cardmarket und damit der direkte Weg zum Preis.
- **`mtg_names`** führt weitere Namen zur Karte: deutsche Namen aus dem Abzug `all_cards` und bei doppelseitigen Karten den Namen jeder Seite. `mtg_names_ambiguous` merkt deutsche Namen, die zwei verschiedenen Karten gehören und deshalb nicht eindeutig sind.
- **`mtg_prints_de`** führt von Set und Sammlernummer zur Scryfall-Kennung des deutschen Drucks. Über sie lädt die App das Bild der deutschen Karte.
- **`mtg_colors`, `mtg_types`, `mtg_legal`, `mtg_stats`** sind Antworten von Scryfall, die für Decks online gefragt und hier gemerkt werden. **`mtg_props`** enthält die Eigenschaften für die Filter der Bibliothek.

Die Spalten `rarity` und `finishes` stehen am Ende der Tabelle, weil die Einlese-Befehle Spalten abzählen ([Datenbank](datenbank.md#schema-und-anderungen)). `finishes` sagt, ob es einen Druck normal, als Foil oder in beiden Ausführungen gibt. Fehlt die Angabe in alten Daten, schließt die App sie aus den Preisen (`CardData.magicFinishesMissing`).

## Yu-Gi-Oh

```mermaid
erDiagram
    ygo_cards ||--o{ ygo_ids : "weitere Kartencodes (andere Motive)"
    ygo_cards ||--o{ ygo_prints : "englische Drucke"
    ygo_cards ||--o{ ygo_prints_de : "deutsche Drucke"
    ygo_cards ||--o{ ygo_names : "deutsche Namen"
    ygo_cards ||--o| ygo_texts : "Kartentext für den Abgleich"
    ygo_cards {
        INTEGER id PK "Kartencode (Passcode)"
        TEXT name
        TEXT name_norm
        TEXT json "die Karte von YGOPRODeck"
    }
    ygo_prints {
        INTEGER id FK
        TEXT set_name
        TEXT set_code "Druckcode, z. B. MAMS-EN016"
    }
    ygo_names {
        TEXT name_norm
        TEXT source "yamlyugi, yamlskill"
    }
```

- **`ygo_cards`** enthält jede Karte von YGOPRODeck mit ihrem vollständigen JSON. Der Schlüssel ist der achtstellige Kartencode, der unten links auf der Karte steht.
- **`ygo_ids`** führt die Kartencodes anderer Motive derselben Karte zur Karte.
- **`ygo_prints`** nennt die englischen Drucke mit Set-Name und Druckcode. **`ygo_prints_de`** nennt die deutschen Drucke mit Druckcode, Set und Seltenheiten aus yaml-yugi.
- **`ygo_names`** enthält deutsche Namen je Quelle. Die Reihenfolge der Quellen legt `ygoGermanSources` fest. Der Name der ersten Quelle steht vorn, abweichende Namen weiterer Quellen bleiben als zweite Namen stehen, weil ältere Auflagen teils anders heißen und der Scan auch sie am Titel erkennen soll. Heißt eine Karte auf Deutsch wie auf Englisch, bekommt sie keinen Eintrag.
- **`ygo_texts`** und **`ygo_text_df`** dienen dem Abgleich des gelesenen Kartentexts im Scan ([Wann ein Ergebnis sicher ist](../scan/sicher.md#kartentext-als-beleg)).
- **`ygo_legal`**, **`ygo_limits`**, **`ygo_kinds`** und **`ygo_props`** tragen Kartenpools, Limits, Kartenarten und die Eigenschaften für Filter.

## Zuordnung zu Cardmarket

Bei Magic ist die Zuordnung geschenkt: Scryfall nennt die Cardmarket-Produktnummer zu jedem Druck.

Bei Yu-Gi-Oh muss die App sie selbst herleiten. Der Kommentar an `YgoResolver` in [`ygo_resolver.dart`](../referenz/code/data.md#ygo-resolver-dart) beschreibt das Problem: Der Katalog von Cardmarket nennt weder Set-Namen noch Seltenheit. Er nennt je Produkt nur den Kartennamen, die Karte (`id_metacard`) und die Erweiterung (`id_expansion`).

```mermaid
flowchart LR
    A["Druck aus YGOPRODeck<br/>Set-Name + Druckcode"] --> B["Kartenliste dieses Sets"]
    B --> C["Welche Cardmarket-Erweiterung<br/>enthält diese Karten?"]
    C --> D["ygo_set_map merkt:<br/>Set gehört zu Erweiterung"]
    D --> E["Produkte der Karte<br/>in dieser Erweiterung"]
    E --> F{"wie viele?"}
    F -- "eines" --> G["Version steht fest"]
    F -- "mehrere" --> H["mehrere Seltenheiten:<br/>günstigstes gilt, oder Auswahl"]
```

1. Das Set wird über seine Kartenliste einer Cardmarket-Erweiterung zugeordnet. Die Kartenliste eines Sets liegt in `ygo_set_names`, das Ergebnis der Zuordnung in `ygo_set_map`.
2. In dieser Erweiterung sucht die App die Produkte der Karte über `id_metacard`. Cardmarket schreibt manche Namen anders als YGOPRODeck. Fehlt ein Name, gilt ein Cardmarket-Name mit genau einem Zeichen Unterschied, wenn der Name lang ist, nur eine Cardmarket-Karte so nah liegt und dieser Name keiner anderen Karte gehört (`_metasOf`).
3. Führt Cardmarket in der Erweiterung mehrere Produkte derselben Karte, sind das verschiedene Seltenheiten. Welche welche ist, steht in keiner Datei. Ohne die Einstellung „Seltenheit abfragen“ gilt das günstigste Produkt, mit ihr wählt der Nutzer ([Wann ein Ergebnis sicher ist](../scan/sicher.md#was-immer-eine-auswahl-bleibt)).

Welche Seltenheit ein Produkt hat, lernt die App nebenbei von der Cardmarket-Webseite und merkt es in `cm_versions` ([Cardmarket-Reiter](../funktionen/cardmarket.md#seltenheit-lernen)).

## Sprache einer Karte

Die Sprache der Oberfläche und die Sprache einer Karte sind unabhängig voneinander. Ein Eintrag der Bibliothek trägt die Sprache seiner Karte. `CardCandidate` führt den englischen Namen (`name`, so führt ihn Cardmarket), den Namen in der Sprache der gescannten Karte (`printedName`) und den deutschen Namen (`germanName`). Suche und Anzeige kennen deshalb beide Namen ([`local_names.dart`](../referenz/code/data.md#local-names-dart)).

## Suche

[`card_search.dart`](../referenz/code/data.md#card-search-dart) sucht für den Deckbau und die Suche von Hand in den lokalen Tabellen, in beiden Sprachen. Die Filter nach Eigenschaften arbeiten auf `mtg_props` und `ygo_props` ([`card_props.dart`](../referenz/code/data.md#card-props-dart)).
