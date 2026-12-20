# Sicherung

Die Sicherung ist der einzige Weg, die Daten des Nutzers von einem Gerät auf ein anderes zu bringen. Sie ist eine einzelne JSON-Datei, die die App schreibt und wieder einliest.

## Was enthalten ist

`exportAppBackup` in [`app_backup.dart`](../referenz/code/core.md#app-backup-dart) setzt die Datei aus den Beiträgen der Dienste zusammen. Jeder Dienst schreibt und liest seinen eigenen Teil.

| Schlüssel in der Datei | Inhalt | Dienst |
| --- | --- | --- |
| `format` | immer `tcg-collector-bibliothek` | `ScanSession` |
| `version` | Fassung der Datei, derzeit 7 (`backupVersion`) | `ScanSession` |
| `exportedAt` | Zeitpunkt der Sicherung | `ScanSession` |
| `folders`, `entries` | Ordner und Einträge der Bibliothek | `ScanSession` |
| `decks`, `deckFolders`, `trades` | Decks, ihre Ordner, Verkäufe und Einkäufe | `TradeStore` |
| `valueHistory` | Wertverlauf der Sammlung | `ValueHistory` |
| `priceAlerts` | Preisalarme | `PriceAlerts` |
| `settings` | Einstellungen und je Karte gemerkte Version | `BackupExtras` |
| `priceHistory` | Preisverlauf je Karte | `BackupExtras` |
| `cardmarketVersions` | gelernte Seltenheiten von Cardmarket-Produkten | `BackupExtras` |
| `sharedCollections`, `sharedImports` | geteilte Sammlungen anderer | `BackupExtras` |

Nicht enthalten ist alles, was die App aus dem Netz neu lädt (Kartendaten, Preise, Bilder) und was am Gerät hängt.

!!! note "Ordner beim Namen"
    Ein Eintrag nennt seinen Ordner in der Sicherung beim Namen, nicht bei der Nummer. Die Nummer gilt nur auf dem Gerät, auf dem sie vergeben wurde.

## Fassungen der Datei

Der Kommentar an `exportBackup` in [`scan_session.dart`](../referenz/code/scan.md#scan-session-dart) führt die Geschichte der Datei:

| Fassung | Neu darin |
| --- | --- |
| 2 | Die Namen stammen aus den Daten statt aus dem Scan. |
| 3 | Decks und Handel |
| 4 | Ordner |
| 5 | Wertverlauf |
| 6 | Preisalarme |
| 7 (seit App 1.35.0) | Einstellungen, Preisverlauf je Karte, geteilte Sammlungen, gelernte Versionen |

Ältere Sicherungen lassen sich weiter einlesen. Jeder Dienst prüft, ob sein Teil vorhanden ist, und überspringt ihn sonst.

## Welche Einstellungen mitgehen

[`backup_extras.dart`](../referenz/code/data.md#backup-extras-dart) teilt alle Schlüssel der Tabelle `meta` in zwei Listen:

- **`settingKeys`** und **`settingPrefixes`**: Was der Nutzer selbst gewählt hat, geht in die Sicherung. Dazu gehören Schlüssel mit dem Anfang `version|`, unter denen die App die zuletzt gewählte Version einer Karte merkt.
- **`notSaved`**: Was bewusst nicht mitgeht, jeweils mit dem Grund im Kommentar. Beispiele: `host_pause` (gilt nur jetzt), `scan_target` (nennt Ordner oder Deck bei einer Nummer, die nach dem Einlesen eine andere ist), `alerts_asked` (hängt an der Erlaubnis für Mitteilungen auf diesem Gerät), `cards_*` und `cm_*` (Stand der geladenen Daten).

!!! warning "Neuer Schlüssel in `meta`"
    Jeder Schlüssel, den die App schreibt, muss in genau einer der beiden Listen stehen. Der Test `test/backup_roundtrip_test.dart` vergleicht die Listen mit dem Code und schlägt fehl, wenn ein Schlüssel fehlt. So kann keine neue Einstellung unbemerkt aus der Sicherung fallen.

## Einlesen

```mermaid
flowchart TB
    A["Datei gewählt"] --> B["ScanSession.checkBackup<br/>Ist das eine Sicherung dieser App?"]
    B -- "nein" --> X["FormatException, nichts geändert"]
    B -- "ja" --> C["db.atomically"]
    subgraph T["ganz oder gar nicht"]
        C --> D["Bibliothek und Ordner"]
        D --> E["Decks und Handel"]
        E --> F["Wertverlauf"]
        F --> G["Preisalarme"]
        G --> H["Einstellungen, Preisverlauf,<br/>geteilte Sammlungen, gelernte Versionen"]
    end
    H --> I{"Einstellungen übernommen?"}
    I -- "ja" --> J["Oberfläche baut sich neu auf"]
    I -- "nein" --> K["fertig"]
    T -. "Fehler" .-> R["Datenbank wie davor,<br/>Dienste lesen ihren Stand neu"]
```

`importAppBackup` prüft die Datei zuerst, ohne etwas zu ändern. Eine fremde oder abgeschnittene Datei ändert nichts. Danach läuft alles in `db.atomically`: Scheitert ein Teil, steht die Datenbank wie davor ([Datenbank](datenbank.md#transaktionen)).

Die Reihenfolge ist nicht beliebig. `BackupExtras` kommt nach der Bibliothek, weil geteilte Sammlungen auf Ordner verweisen, die schon da sein müssen.

### Ersetzen oder dazu

Der Nutzer wählt, ob die Sicherung den Bestand ersetzt oder dazukommt (`replace`).

| Teil | Ersetzen | Dazu |
| --- | --- | --- |
| Bibliothek, Decks, Handel | Bestand wird ersetzt | Einträge kommen dazu |
| Wertverlauf | gilt der der Sicherung | bleibt der des Geräts |
| Preisalarme | werden ersetzt, außer mit `keepAlerts` | kommen dazu |
| Einstellungen, geteilte Sammlungen | gelten die der Sicherung | bleiben die des Geräts, nur Fehlendes kommt dazu |
| Preisverlauf, gelernte Versionen | kommen immer dazu, nichts wird gelöscht | kommen immer dazu |

Preisverlauf und gelernte Versionen behandelt der Code als Tatsachen: Ein Preis an einem Tag bleibt wahr, gleich von welchem Gerät er stammt.

Wurden Einstellungen übernommen, meldet `BackupResult.settings` das, und die App baut ihre Oberfläche neu auf ([Start und Lebenszyklus](../architektur/lebenszyklus.md#loschen-und-wiederherstellen)).

## Andere Wege hinein und hinaus

Die Sicherung ist nicht der einzige Export. Für den Austausch mit Menschen und anderen Apps gibt es Textlisten, CSV-Dateien und geteilte Sammlungen ([Bibliothek](../funktionen/bibliothek.md#import-und-export), [Teilen](../funktionen/teilen.md)). Nur die Sicherung ist vollständig und verlustfrei.
