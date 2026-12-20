# Kartenbilder

Kartenbilder sind die größte Datenmenge der App und kommen von zwei fremden Servern. Zwei Klassen teilen sich die Arbeit: [`CardImageStore`](../referenz/code/core.md#cached-image-dart) lädt und speichert einzelne Bilder, [`CardImageDownload`](../referenz/code/data.md#image-download-dart) lädt auf Wunsch viele Bilder vorab.

## Einmal laden, dann vom Gerät

```mermaid
flowchart TB
    A["Bild gebraucht<br/>(Anzeige, Bildvergleich im Scan, Teilen)"] --> B{"Datei auf dem Gerät?"}
    B -- "ja" --> Z["aus der Datei zeigen"]
    B -- "nein" --> C{"als fehlend gemerkt<br/>oder Server pausiert?"}
    C -- "ja" --> Y["kein Abruf, Platzhalter"]
    C -- "nein" --> D["HostGate: warten, bis ein Abruf dran ist"]
    D --> E["Abruf mit Kennung Deckfux/Version"]
    E -- "200" --> F["Datei speichern"] --> Z
    E -- "404" --> G["im Ordner ohne/ merken"] --> Y
    E -- "429 oder 403" --> H["HostPause merkt die Pause"] --> Y
```

- **Ort.** Die Bilder liegen im Ordner `kartenbilder` neben der Datenbank (`getApplicationSupportDirectory()`). Der Dateiname leitet sich aus der Adresse ab, mit dem Server vorn (`fileName`).
- **Einmal abrufen.** Liegt die Datei vor und ist nicht leer, geht kein Abruf hinaus. Der Kommentar an `CardImageStore` nennt den Grund: YGOPRODeck verlangt, Bilder nur einmal abzurufen und lokal zu halten.
- **Fehlende Bilder.** Antwortet der Server mit 404, legt die App eine Marke im Unterordner `ohne` ab und fragt sechs Stunden lang nicht erneut (`missingFor`). Nach einem anderen Fehlschlag wartet sie 20 Sekunden (`failedFor`).
- **Ergebnis.** `fetch` meldet eines von fünf Ergebnissen (`ImageFetch`): schon vorhanden, neu gespeichert, fehlt beim Server, Server bremst, fehlgeschlagen.

Das Widget `CardImage` zeigt ein Bild über diesen Speicher an. Bildschirme rufen keine Bildadressen selbst ab.

## Welche Bilder

| Spiel | Adresse | Größe |
| --- | --- | --- |
| Magic | `cards.scryfall.io/small/front/…/<Scryfall-Kennung>.jpg` (`magicImageUrl`) | im Mittel rund 13 KB |
| Yu-Gi-Oh | `image_url_small` aus dem JSON der Karte bei YGOPRODeck | im Mittel rund 28 KB |

Die mittleren Größen stehen in `averageImageBytes` und wurden laut Kommentar am 08.12.2026 an 39 Magic- und 20 Yu-Gi-Oh-Bildern gemessen. Sie dienen nur der Schätzung vor einem Download.

Für deutsche Magic-Karten gibt es eigene Bilder (`mtg_prints_de`). Für Yu-Gi-Oh bietet keine der Quellen deutsche Bilder (`README.de.md`, Abschnitt „Datenquellen“).

## Bilder vorab laden

Die Vorgabe ist „bei Bedarf“. Wer will, lädt in den Einstellungen alle Bilder eines Spiels oder einzelne Sets vorab. `README.de.md` nennt als Größenordnung (Stand 08.12.2026) rund 1,5 GB für Magic, rund 2,2 GB mit deutschen Drucken und rund 420 MB für Yu-Gi-Oh.

Der Download ist ein Zustandsautomat (`ImagePhase`):

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> counting: etwas gewählt
    counting --> loading: es fehlen Bilder
    counting --> idle: alles da
    loading --> idle: fertig
    loading --> waitingWifi: nicht im WLAN
    loading --> waitingLimit: Server bittet um Ruhe (429)
    loading --> waitingNet: kein Netz
    loading --> paused: von Hand angehalten
    waitingWifi --> loading: WLAN da
    waitingLimit --> loading: Pause um
    waitingNet --> loading: neuer Versuch
    paused --> loading: fortgesetzt
```

Wichtige Eigenschaften:

- **Die Liste kommt aus den Daten auf dem Gerät.** `imageUrls` liest die Bildadressen eines Spiels oder Sets aus den Kartendaten. Eine Abfrage im Netz braucht es dafür nicht. Das Zählen und Planen läuft im Isolate (`stockImages`, `listImageSets`, `planImages`).
- **Was gewählt ist, bleibt gewählt.** Die Auswahl liegt in `meta` (`images_wanted`). Kommen mit neuen Kartendaten Karten dazu, holt `ensure()` deren Bilder beim nächsten Mal nach. `HomeShell` ruft `ensure()` nach jedem Auffrischen auf.
- **Nur im WLAN.** Mit der Vorgabe „Nur im WLAN laden“ (`images_wifi_only`) wartet der Download ohne WLAN. `deviceOnWifi` bestimmt das ohne eigenes Paket: Die WLAN-Schnittstelle (`en0` beim iPhone, `wlan…` unter Android) hat nur dann eine Adresse, wenn das Gerät verbunden ist. Lässt es sich nicht sagen, gilt „nein“.
- **Rücksicht.** Vorab lädt die App höchstens fünf Yu-Gi-Oh-Bilder pro Sekunde und vier Magic-Bilder zugleich ([Netz und Abruflimits](netz.md#baustein-3-schleuse-fur-bilder)).
- **Der Bildschirm bleibt an**, solange die Seite „Kartenbilder“ offen ist und geladen wird (`KeepAwakeWhile`).

## Beim Löschen

„Alle Daten löschen“ entfernt auch den Bildspeicher ([`app_reset.dart`](../referenz/code/core.md#app-reset-dart)). In der Sicherung sind Bilder nicht enthalten, sie lassen sich jederzeit neu laden.
