# Datenbank

Alles auf dieser Seite steht in [`lib/data/app_db.dart`](../referenz/code/data.md#app-db-dart), wenn nichts anderes genannt ist.

## Die Datei

| | |
| --- | --- |
| Ort | `tcg_collector.sqlite` im Ordner aus `getApplicationSupportDirectory()` |
| Zugriff | Paket `sqlite3`, synchron, SQL von Hand |
| `journal_mode` | `WAL`: Leser und ein Schreiber stören sich nicht |
| `busy_timeout` | 10 Sekunden: Ein zweiter Schreiber wartet, statt sofort zu scheitern |
| `synchronous` | `NORMAL` |

Im selben Ordner liegen vorübergehend die heruntergeladenen Dateien der Datenquellen und dauerhaft die Dateien mit den Bild-Hashes (`ArtHashIndex` bekommt den Ordner der Datenbank).

## Schema und Änderungen

Es gibt keine Versionsnummer des Schemas und keine Migrationsdateien. Jedes Öffnen bringt die Datei in drei Schritten auf den aktuellen Stand:

```mermaid
flowchart TB
    A["sqlite3.open(path), PRAGMAs setzen"] --> B["_schema ausführen<br/>CREATE TABLE IF NOT EXISTS …<br/>CREATE INDEX IF NOT EXISTS …"]
    B --> C["Liste später hinzugekommener Spalten<br/>ALTER TABLE … ADD COLUMN …<br/>Fehler heißt: gibt es schon"]
    C --> D["Einmalige Umzüge<br/>erkennbar an Daten oder an einem Eintrag in meta"]
    D --> E["Datenbank bereit"]
```

1. **Grundschema.** `_schema` ist ein SQL-Text mit allen Tabellen und Indizes, durchgehend mit `IF NOT EXISTS`. Auf einer neuen Datei legt er alles an, auf einer bestehenden ändert er nichts.
2. **Neue Spalten.** Eine Liste von `ALTER TABLE … ADD COLUMN`-Befehlen wird bei jedem Öffnen ausgeführt. Gibt es die Spalte schon, schlägt der Befehl fehl, und der Fehler wird verschluckt. Jeder Eintrag trägt einen Kommentar mit Zweck und Version.
3. **Einmalige Umzüge.** Zwei Umzüge von Daten laufen nur, wenn sie nötig sind: Zeilen der alten Tabelle `deck_cards` ziehen nach `deck_entries` (erkennbar daran, dass `deck_cards` noch Zeilen hat), und Set-Namen mit HTML-Zeichen werden einmal bereinigt (erkennbar am Eintrag `ygo_set_names_text` in `meta`).

!!! tip "Eine Spalte oder Tabelle hinzufügen"
    - Neue Tabelle: mit `CREATE TABLE IF NOT EXISTS` in `_schema` eintragen.
    - Neue Spalte an einer bestehenden Tabelle: als `ALTER TABLE`-Zeile mit Kommentar an die Liste anhängen und **nicht** zusätzlich in `_schema` eintragen. Sonst hätten neue Installationen die Spalte an anderer Stelle als alte, und Befehle, die Spalten abzählen, kämen durcheinander. Der Kommentar an `mtg_prints.rarity` nennt genau diesen Fall.
    - Soll die Spalte in die Sicherung, muss sie auch dort eingetragen werden ([Sicherung](sicherung.md)).
    - Das erzeugte [Datenbankschema](../referenz/datenbankschema.md) zeigt die Spalte nach dem nächsten Bau der Dokumentation von selbst.

Das Verfahren kann Spalten und Tabellen nur hinzufügen. Umbenennen oder Entfernen bräuchte einen eigenen Umzug nach dem Muster von Schritt 3.

## Tabellen im Überblick

Die Tabellen lassen sich in vier Gruppen lesen. Alle Spalten stehen im [Datenbankschema](../referenz/datenbankschema.md).

| Gruppe | Tabellen |
| --- | --- |
| Daten des Nutzers | `library`, `folders`, `decks`, `deck_entries`, `deck_folders`, `sales`, `price_alerts`, `value_history`, `price_history`, `shared_collections`, `shared_imports`, `cm_versions`, `meta` |
| Cardmarket | `products`, `sealed`, `prices`, `ygo_set_map`, `ygo_set_names` |
| Magic | `mtg_prints`, `mtg_names`, `mtg_names_ambiguous`, `mtg_prints_de`, `mtg_colors`, `mtg_legal`, `mtg_types`, `mtg_stats`, `mtg_props` |
| Yu-Gi-Oh | `ygo_cards`, `ygo_ids`, `ygo_prints`, `ygo_names`, `ygo_name_checks`, `ygo_prints_de`, `ygo_texts`, `ygo_text_df`, `ygo_props`, `ygo_legal`, `ygo_limits`, `ygo_kinds` |

Dazu kommen `card_texts` (Kartentexte für die Anzeige) und `deck_cards` (leer, nur noch für den Umzug alter Decks).

### Daten des Nutzers

```mermaid
erDiagram
    folders ||--o{ library : "folder_id"
    deck_folders ||--o{ decks : "folder_id"
    decks ||--o{ deck_entries : "deck_id"
    library {
        INTEGER id PK
        TEXT card_json "die Karte selbst"
        TEXT alternatives_json "weitere mögliche Versionen"
        INTEGER quantity
        TEXT condition
        TEXT language
        INTEGER foil
        REAL buy_price
        INTEGER version_open "Version noch ungeprüft"
        TEXT rarity "Yu-Gi-Oh, von Hand"
        INTEGER folder_id FK
        INTEGER proxy
        TEXT added_at
    }
    folders {
        INTEGER id PK
        TEXT name
    }
    decks {
        INTEGER id PK
        TEXT game
        TEXT name
        TEXT format
        INTEGER bracket "EDH, 1 bis 5"
        INTEGER folder_id FK
    }
    deck_entries {
        INTEGER id PK
        INTEGER deck_id FK
        TEXT name
        INTEGER quantity
        TEXT version_key "leer: Version offen"
        TEXT card_json
        TEXT zone "main, side, extra"
        INTEGER proxy
        INTEGER commander
    }
    deck_folders {
        INTEGER id PK
        TEXT name
    }
    sales {
        INTEGER id PK
        TEXT kind "verkauf oder einkauf"
        TEXT card_json
        INTEGER quantity
        REAL price
        TEXT status
        TEXT copy_json "Angaben des Exemplars"
        TEXT moved_json "bewegte Exemplare"
    }
    price_alerts {
        INTEGER id PK
        INTEGER id_product
        INTEGER foil
        REAL target
        INTEGER above
        TEXT reached_at
    }
```

Drei Eigenheiten sind wichtig:

- **Keine Fremdschlüssel in SQL.** Die Beziehungen im Bild bestehen nur in der Logik der Dienste. Löscht man einen Ordner, räumt der Dienst die Verweise selbst auf.
- **Karten als JSON.** `library.card_json`, `deck_entries.card_json`, `sales.card_json` und `price_alerts.card_json` enthalten die Karte, wie `CardCandidate` sie beschreibt ([`models.dart`](../referenz/code/data.md#models-dart)). Der Bezug zu einem Preis läuft über die Cardmarket-Produktnummer darin.
- **Verkäufe hängen lose an der Bibliothek.** `sales.copy_json` und `sales.moved_json` merken sich, welche Exemplare zum Verkauf stehen und welche die Bibliothek dabei verlassen haben oder in sie gekommen sind ([Handel](../funktionen/handel.md)).

### Die Tabelle `meta`

`meta` ist ein einfacher Speicher für Schlüssel und Wert (`meta(key)`, `setMeta(key, value)`). Darin liegen:

- alle Einstellungen der App ([Einstellungen](../funktionen/einstellungen.md)),
- die Stände der Datenquellen: wann zuletzt geprüft, welche Fassung, welches ETag (zum Beispiel `cm_prices_1_checked`),
- vom Server erbetene Pausen (`host_pause`) und das Protokoll des Wachhaltens (`wach_log`),
- Marken für erledigte einmalige Umzüge.

Welche Schlüssel in die Sicherung gehören, legt [`backup_extras.dart`](../referenz/code/data.md#backup-extras-dart) fest.

## Isolates

Lange Arbeit läuft über `runInIsolate` in einem eigenen Isolate. Dabei gelten zwei Regeln:

1. **Jeder Isolate öffnet seine eigene Verbindung.** Übergeben wird der Pfad der Datei, nie ein `AppDb` oder eine Verbindung. Die Funktionen, die im Isolate laufen, sind deshalb Funktionen auf oberster Ebene mit einem `dbPath` als erstem Argument, zum Beispiel `importScryfallFile(dbPath, filePath)`.
2. **Die Sprache wandert mit.** Ein neuer Isolate beginnt mit Deutsch. `runInIsolate` setzt darin `appLanguage` auf die Sprache der Oberfläche, weil Fehlermeldungen aus dem Isolate in der Oberfläche erscheinen.

In Isolates laufen das Einlesen aller großen Dateien ([`card_data.dart`](../referenz/code/data.md#card-data-dart), [`cardmarket_data.dart`](../referenz/code/data.md#cardmarket-data-dart)), die Planung der Bilddownloads ([`image_download.dart`](../referenz/code/data.md#image-download-dart)), die Bildverarbeitung des Mehrfach-Scans ([`multi_scan.dart`](../referenz/code/scan.md#multi-scan-dart)) und das Verkleinern der Vorschaubilder beim Teilen ([`share_thumbs.dart`](../referenz/code/share.md#share-thumbs-dart)).

### Einlesen ohne die Oberfläche zu sperren

SQLite erlaubt nur einen Schreiber. Ein Import, der die Datenbank über Sekunden festhält, ließe jede Änderung in der Oberfläche warten. Die Importe vermeiden das auf zwei Wegen:

- **Erst daneben, dann kurz übernehmen.** `importCardmarketFile` liest die Datei zuerst in eine eigene, vorübergehende Datenbank und übernimmt am Ende in kurzen Abschnitten. Der Kommentar nennt den Anlass: Ein Stresstest fand „database is locked“ beim Ändern eines Status, solange der Import die Datenbank festhielt.
- **Erst sammeln, dann in einem Schritt schreiben.** `importScryfallGermanFile` liest die rund 3 GB große Datei Zeile für Zeile, wertet nur deutsche Zeilen aus und schreibt erst am Ende in einem kurzen Schritt.

Große JSON-Dateien werden nicht als Ganzes in den Speicher geladen. [`json_object_stream.dart`](../referenz/code/data.md#json-object-stream-dart) zerlegt den Datenstrom in einzelne Objekte.

## Transaktionen

`atomically(body)` führt einen Block ganz oder gar nicht aus. Es arbeitet mit Sicherungspunkten (`SAVEPOINT`), lässt sich deshalb schachteln, und wirft der Block, steht die Datenbank danach so da wie davor. Das Einlesen einer Sicherung nutzt das, um bei einem Fehler nichts halb zu ersetzen ([Sicherung](sicherung.md)).

## In Tests

`AppDb.at(path)` öffnet eine Datenbank an einem festen Ort. Tests legen damit eine Datei in einem temporären Ordner an und bauen die Dienste darauf, ohne Gerät und ohne `path_provider`.
