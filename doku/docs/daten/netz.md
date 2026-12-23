# Netz und Abruflimits

Die App spricht mit fremden Servern, die sie kostenlos nutzen darf. Sie hält deshalb Abstand zwischen Abrufen, gibt sich zu erkennen und hört auf, sobald ein Server darum bittet. Diese Seite beschreibt die drei Bausteine dafür und nennt alle Adressen.

## Alle Adressen

Die vollständige Liste steht als `networkHosts` in [`network_info.dart`](../referenz/code/settings.md#network-info-dart). Der Test `test/network_info_test.dart` vergleicht sie mit den Adressen im Code, damit keine Verbindung unbemerkt dazukommt. Die App zeigt dieselbe Liste unter „Über Deckfux, Datenverkehr“ mit Ziel, Zeitpunkt und Inhalt jeder Verbindung.

| Adresse | Wofür |
| --- | --- |
| `api.scryfall.com` | Magic: Sets, Suche, einzelne Karten, Bannlisten, Game Changer |
| `data.scryfall.io` | Magic: die Gesamtabzüge |
| `cards.scryfall.io` | Magic: Kartenbilder |
| `db.ygoprodeck.com` | Yu-Gi-Oh: Karten und Datenfassung |
| `images.ygoprodeck.com` | Yu-Gi-Oh: Kartenbilder |
| `dawnbrandbots.github.io` | Yu-Gi-Oh: deutsche Namen und Drucke, Liste der verbotenen und limitierten Karten |
| `downloads.s3.cardmarket.com` | Preise und Katalog |
| `backend.commanderspellbook.com` | EDH: Combos und Bracket-Schätzung |
| `www.cardmarket.com` | Die Webseite im Cardmarket-Reiter. In den Fassungen für die Stores zeigt der Reiter nur Cardmarket und beim Bezahlen PayPal, andere Links öffnet der Browser des Geräts; die unsichtbare Abfrage der Yu-Gi-Oh-Seltenheiten gibt es nur in der Fassung von GitHub |
| `api.github.com` | Neueste Version der App (nur Android) |
| `github.com`, `release-assets.githubusercontent.com` | Dateien mit den Bild-Hashes, Download einer neuen Version |
| `ko-fi.com` | Link „Deckfux unterstützen“, öffnet den Browser (nur in der Fassung von GitHub) |

Jeder Abruf der App selbst nennt die Kennung `Deckfux/<Version>` als `User-Agent` (`ApiClient.headers`). Mehr als Name und Version nennt die App nicht.

## Baustein 1: Abstand zwischen Abrufen

[`ApiClient`](../referenz/code/data.md#api-client-dart) führt je Server eine Warteschlange und lässt Abrufe nur mit Mindestabstand hinaus.

| Server | Mindestabstand | Entspricht | Grenze des Servers laut Kommentar im Code |
| --- | --- | --- | --- |
| `api.scryfall.com` | 510 ms | unter 2 Abrufen pro Sekunde | 2 pro Sekunde für Suche und Sammelabruf, sonst 10 |
| `db.ygoprodeck.com` | 120 ms | unter 9 Abrufen pro Sekunde | 20 pro Sekunde |
| `backend.commanderspellbook.com` | 1000 ms | 1 Abruf pro Sekunde | keine Zahl genannt |

Die Grenzen der Server hat der Autor laut Kommentar am 19.12.2026 nachgelesen. Jeder Abruf hat eine Zeitgrenze von 30 Sekunden.

`ApiClient` bietet drei Abrufarten: `getJson` (bei 404 kommt `null` zurück), `getJsonIfChanged` mit ETag (bei 304 und 404 kommt `null` zurück) und `postJson`.

## Baustein 2: Pause nach einer Abweisung

[`HostPause`](../referenz/code/core.md#host-pause-dart) merkt, welcher Server um Ruhe gebeten hat und bis wann. Bis dahin geht kein Abruf mehr an ihn, weder für Kartendaten noch für Bilder.

```mermaid
stateDiagram-v2
    [*] --> Frei
    Frei --> Pause: Antwort 429<br/>(bei Scryfall und YGOPRODeck auch 403)
    Pause --> Frei: Pause abgelaufen
    Pause --> Pause: erneute Abweisung<br/>Dauer verdoppelt, höchstens 6 h
    Frei --> Frei: Antwort 200<br/>Zähler zurück
```

| Regel | Wert | Stelle |
| --- | --- | --- |
| Dauer, wenn der Server `Retry-After` schickt | der genannte Wert | `HostPause.note` |
| Dauer ohne `Retry-After`, Scryfall | 30 Sekunden | `HostPause.base` |
| Dauer ohne `Retry-After`, YGOPRODeck | 1 Stunde | `HostPause.base` |
| Dauer ohne `Retry-After`, andere | 5 Minuten | `HostPause.base` |
| Bei Wiederholung | jedes Mal doppelt so lang | `HostPause.note` |
| Längste Pause | 6 Stunden | `HostPause.longest` |

Drei Feinheiten:

- **Die Pause gilt für alle.** Es gibt eine gemeinsame Instanz (`HostPause.shared`), die `ApiClient`, der Bildspeicher, der Bilddownload, die Update-Prüfung und der Abruf der Hash-Dateien fragen.
- **Die Pause übersteht einen Neustart.** `HomeShell` speichert sie unter `host_pause` in `meta` und stellt sie beim Start wieder her. Wer die App in der Sperrstunde von YGOPRODeck schließt und öffnet, fragt sonst gleich wieder an. Abgelaufene Pausen und solche, die länger als sechs Stunden dauern sollen (verstellte Uhr), zählen beim Wiederherstellen nicht.
- **Auch Wartende gehen nicht mehr hinaus.** `ApiClient._turn` prüft die Pause vor und nach dem Warten in der Schlange. Weist der Server einen Abruf ab, während andere schon warten, werden auch sie nicht mehr geschickt. Der Kommentar begründet das damit, dass Scryfall genau das Nachschicken nach einem 429 verbietet.

Ein Abruf an einen pausierten Server scheitert sofort mit `ApiException(429)`, ohne das Netz zu berühren.

## Baustein 3: Schleuse für Bilder

Bilder laufen nicht über `ApiClient`, sondern über [`HostGate`](../referenz/code/core.md#host-gate-dart). Ein Album mit tausend Karten oder der Bildvergleich im Scan würde sonst Dutzende Bilder im selben Augenblick abrufen.

| Server | Regel | Stelle |
| --- | --- | --- |
| `images.ygoprodeck.com` | höchstens 10 Bilder pro Sekunde, beim Vorab-Laden 5 | `CardImageStore.gateFor`, `image_download.dart` |
| `cards.scryfall.io` | höchstens 8 Abrufe zugleich, beim Vorab-Laden 4 | wie oben |

Die Schleuse ordnet außerdem: Dringende Abrufe (ein Bild, das gerade angezeigt wird) kommen vor denen im Hintergrund, und unter den dringenden der jüngste zuerst. Was zuletzt auf den Bildschirm kam, ist das, was man gerade ansieht. Warten zu viele dringende Abrufe, fallen die ältesten weg (`enter` gibt dann `false` zurück).

## Fehler und fehlendes Netz

- **Auffrischen im Hintergrund schweigt.** `CardLookup.warmUp` fängt jeden Fehler. Ohne Netz bleibt der letzte Stand, und die nächste Gelegenheit versucht es erneut.
- **Von Hand ausgelöste Downloads melden Fehler.** Die Einstellungen zeigen, was schiefging. `ApiException` trägt Statuscode und Server.
- **Fehlende Bilder werden gemerkt.** Antwortet ein Bildserver mit 404 oder scheitert ein Abruf, fragt die Anzeige sechs Stunden lang nicht erneut (`CardImageStore.missingFor`).

## Eine neue Verbindung hinzufügen

1. Den Abruf über `ApiClient` führen, damit Kennung, Pause und Zeitgrenze gelten. Braucht der Server einen Mindestabstand, ihn in `_spacing` eintragen.
2. Die Adresse in `networkHosts` und in die Beschreibung auf der Seite „Datenverkehr“ aufnehmen. Der Test `network_info_test` schlägt sonst fehl.
3. `PRIVACY.md` ergänzen, wenn der Server dabei etwas über den Nutzer erfährt.
