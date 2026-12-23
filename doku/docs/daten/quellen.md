# Datenquellen und Aktualisierung

Die App enthält keine fest eingebauten Listen. Alle Kartendaten, Preise und Listen lädt sie selbst und hält sie aktuell. Diese Seite nennt jede Quelle mit Adresse, Frist und Stelle im Code.

## Übersicht

| Was | Quelle und Adresse | Wann geladen | Code |
| --- | --- | --- | --- |
| Preise beider Spiele | Cardmarket, `downloads.s3.cardmarket.com/productCatalog/priceGuide/price_guide_<n>.json` | Prüfung höchstens alle 3 Stunden, geladen nur bei geänderter Datei | `CardmarketData` |
| Katalog Yu-Gi-Oh (Einzelkarten und versiegelte Produkte) | Cardmarket, `…/productList/products_singles_3.json`, `…/products_nonsingles_3.json` | wie die Preise | `CardmarketData` |
| Magic, alle englischen Drucke | Scryfall, Gesamtabzug `default_cards` (Liste unter `api.scryfall.com/bulk-data`) | einmal ganz, gepackt rund 81 MB | `CardData` |
| Magic, neue und gewachsene Sets | Scryfall, `api.scryfall.com/sets` und `…/cards/search` | Prüfung höchstens alle 24 Stunden | `CardData._updateMagic` |
| Magic, deutsche Namen und Bilder deutscher Drucke | Scryfall, Gesamtabzug `all_cards` (gepackt rund 408 MB, entpackt rund 3 GB), danach je Set | einmal ganz, dann mit jedem neuen oder gewachsenen Set | `CardData._downloadMagicGerman` |
| Yu-Gi-Oh, alle Karten englisch | YGOPRODeck, `db.ygoprodeck.com/api/v7/cardinfo.php?misc=yes` | wenn sich die Datenfassung ändert (`checkDBVer.php`) | `CardData` |
| Yu-Gi-Oh, deutsche Namen und Drucke | yaml-yugi, `dawnbrandbots.github.io/yaml-yugi/cards.json` und `skill.json` | bei geänderter Datei, Prüfung wöchentlich oder bei neuen Karten | `CardData._downloadYgoGerman` |
| Magic, Bannlisten | Scryfall, Suche nach verbotenen und eingeschränkten Karten | höchstens alle 24 Stunden | `Legality` |
| Yu-Gi-Oh, verbotene und limitierte Karten | yaml-yugi-limit-regulation, `dawnbrandbots.github.io/yaml-yugi-limit-regulation` | höchstens alle 24 Stunden, nur bei geänderter Datei | `Legality` |
| Magic, Game Changer | Scryfall, Suche `is:gamechanger` | höchstens einmal täglich | `edh_brackets.dart` |
| EDH, Combos und Bracket-Schätzung | Commander Spellbook, `backend.commanderspellbook.com/estimate-bracket` | nur wenn sich die Deckliste geändert hat | `edh_brackets.dart` |
| Bild-Hashes der Kartenmotive | GitHub-Release `kartenhashes` im öffentlichen Download-Repository `StoveCode/DeckFux` | alle 14 Tage | `ArtHashIndex` |
| Neueste Version der App | GitHub, `api.github.com/repos/StoveCode/DeckFux/releases/latest` | höchstens einmal täglich, nur die Fassung von GitHub auf Android | `UpdateCheck` |
| Kartenbilder | `cards.scryfall.io`, `images.ygoprodeck.com` | bei Bedarf oder vorab | [Kartenbilder](bilder.md) |

Die Zahl im Dateinamen von Cardmarket ist die Nummer des Spiels dort: 1 für Magic, 3 für Yu-Gi-Oh (`Game.cardmarketId`). Magic braucht von Cardmarket nur die Preise, weil Scryfall zu jedem Druck die Cardmarket-Produktnummer liefert. Yu-Gi-Oh braucht zusätzlich den Katalog, um Karten den Produkten zuzuordnen ([Kartendaten](kartendaten.md#zuordnung-zu-cardmarket)).

!!! note "Yugipedia"
    Yugipedia wird nicht abgerufen, weil die Seite automatische Abrufe sperrt (`README.de.md`, Abschnitt „Datenquellen“). Namen aus dieser früheren Quelle räumt `writeYgoGermanNames` aus älteren Datenbanken ab.

## Wer löst das Laden aus

```mermaid
sequenceDiagram
    participant H as HomeShell._refresh()
    participant L as CardLookup.warmUp()
    participant CM as CardmarketData
    participant CD as CardData
    participant LG as Legality
    participant AH as ArtHashIndex
    H->>L: Start, Rückkehr, stündlich
    loop je gewähltem Spiel
        L->>CM: ensure(game)
        Note over CM: letzte Prüfung jünger als 3 h? Dann nichts.<br/>Sonst Abruf mit ETag, laden nur bei Änderung.
        L->>L: Resolver vorwärmen (Set-Listen)
        L->>AH: refresh(game)
    end
    L->>CD: refreshIfDue()
    Note over CD: Magic: neue und gewachsene Sets.<br/>Yu-Gi-Oh: neue Datenfassung, deutsche Dateien.
    L->>LG: refreshIfDue(activeGames)
    L-->>H: fertig, Fehler bleiben still
    H->>H: Bibliothek neu rechnen, Alarme prüfen
```

`_refresh()` läuft oft, aber jede Quelle entscheidet selbst, ob sie fällig ist. Die Fristen stehen als Konstanten im Code (`CardmarketData.checkEvery`, `ArtHashIndex.maxAge`) oder als Vergleich mit dem zuletzt in `meta` gespeicherten Zeitpunkt. In den Einstellungen lässt sich jede Quelle von Hand sofort neu laden (`force`).

## Nur laden, was sich geändert hat

Drei Mechanismen sparen Datenverkehr:

1. **ETag.** Dateien von Cardmarket und yaml-yugi werden mit der Kennung der zuletzt geladenen Fassung angefragt (`If-None-Match`). Antwortet der Server mit „nicht geändert“ (304), wird nichts übertragen. Die Kennung liegt in `meta`. Die Dateien mit den Bild-Hashes haben keine solche Prüfung, sie werden nach 14 Tagen neu geholt.
2. **Datenfassung.** YGOPRODeck nennt unter `checkDBVer.php` die Fassung seiner Daten. Nur wenn sie sich ändert, lädt die App alle Karten neu.
3. **Kartenzahl je Set.** Für Magic vergleicht `magicSetIsDue` die Kartenzahl, die Scryfall heute für ein Set nennt, mit der Zahl der Drucke auf dem Gerät und der Zahl beim letzten Laden. Geladen werden nur Sets, die neu oder gewachsen sind. Promos, Secret Lair und The List bekommen laufend neue Karten und würden sonst nie vollständig.

## Datenpakete

Der Nutzer wählt je Spiel, ob er die Kartendaten lädt. `CardData` kennt dafür Pakete (`DataPackage`): ein Spiel in einer Sprache mit der Größe des Downloads. Englisch ist die Grundlage, Deutsch ergänzt Namen und Drucke. Wer Deutsch lädt, bevor die Grundlage da ist, bekommt sie zuerst, weil ein deutscher Name allein zu keiner Karte führt.

`missingPackages` nennt, was bis zur Vollständigkeit fehlt. Dazu zählen auch Daten aus alten Fassungen der App, denen etwas fehlt, zum Beispiel die Seltenheit der Magic-Drucke. So zieht ein Update der App fehlende Felder nach, ohne dass der Nutzer alles löschen muss.

## Während eines großen Downloads

- Der Bildschirm bleibt an: Die Einstellungen führen den Download in `KeepAwake.during(job)` aus. Sonst sperrt sich das Gerät, das System hält die App an, und der Download bricht ab.
- Heruntergeladen wird in eine Datei im Ordner der Datenbank, eingelesen in einem Isolate, danach wird die Datei gelöscht.
- Nach neuen Daten verwirft `CardLookup.clearCache()` gemerkte Treffer des Scans, und die Bibliothek rechnet ihre Werte neu.

## Was bei Bedarf online gefragt wird

Nicht alles liegt vorab auf dem Gerät. Für Decks fragt die App nach, was die Kartendaten nicht enthalten: Farben, Typen und erlaubte Formate je Magic-Karte bei Scryfall. Die Antworten werden in `mtg_colors`, `mtg_types`, `mtg_legal` und `mtg_stats` gemerkt und nach einem neuen Set neu gefragt. Ohne Netz bleibt der letzte Stand.

Auch der Scan fragt online, wenn die lokalen Daten eine Karte nicht kennen oder nicht geladen sind ([Nachschlagen](../scan/nachschlagen.md)).
