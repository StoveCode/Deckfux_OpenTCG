# Abstimmen und Nachschlagen auslösen

Ein einzelnes Bild reicht nicht. Der Kommentar an `ScanAggregator` nennt ein Beispiel aus dem Fototest: gelesen wurde 119 statt 169. Dieser Schritt sammelt die Ergebnisse mehrerer Bilder, lässt sie abstimmen und entscheidet, wann genug gelesen ist. Beides steht in [`scan_aggregator.dart`](../referenz/code/scan.md#scan-aggregator-dart).

## Abstimmen

`ScanAggregator` hält die letzten Bilder in einem Fenster.

| Einstellung | Wert | Bedeutung |
| --- | --- | --- |
| `window` | 14 | So viele Bilder gehen in die Abstimmung ein. |
| `minVotes` | 3 | Eine Kennung (Nummer, Jahr, Set, Codes) zählt erst, wenn so viele Bilder übereinstimmen. |
| `maxAge` | 5 Sekunden | Ältere Bilder stimmen nicht mehr mit. |

Die Regel hinter `minVotes` steht im Code: Ein einmal gelesener Wert kann ein Lesefehler sein und darf nie zu einer Übernahme ohne Rückfrage führen.

`maxAge` liegt knapp über der längsten Wartezeit auf eine Kennung (`LookupGate.extended`). Eine früh einmal gelesene Nummer zählt so noch mit, wenn sie kurz vor Ablauf bestätigt wird. Ohne die Grenze reichte das Fenster mit der hochauflösenden Kamera, bei der ein Bild länger dauert, viele Sekunden zurück.

Das Ergebnis ist ein `ScanSnapshot`: je Merkmal der Wert mit der Zahl seiner Stimmen (`Voted`), die Titel als Liste nach Stimmen, das erkannte Spiel und zwei Uhren.

| Uhr | Läuft seit |
| --- | --- |
| `sinceFirstName` | dem ersten Bild mit diesem Titel |
| `sinceFirstIdentifier` | dem ersten Bild mit einer Kennung |

Titel werden nachsichtig verglichen. `sameTitleRead` wertet zwei Lesungen als denselben Titel, wenn sie nach der Normalisierung zu vier Fünfteln gleich sind. Titel unter sechs Zeichen müssen gleich sein, sonst wären „Wald“ und „Wal“ einer.

## Wann nachgeschlagen wird

`LookupGate.ready` beantwortet nach jedem Bild die Frage: Ist genug gelesen, um nachzuschlagen? Zu früh nachzuschlagen kostet die Kennung, die den Druck bestimmt. Zu spät fühlt sich der Scan langsam an.

| Frist | Wert | Bedeutung |
| --- | --- | --- |
| `patience` | 2,5 s | So lange wartet der Scan nach dem ersten Titel auf eine Kennung. |
| `extended` | 4,5 s | Wartezeit, wenn schon einmal eine Kennung oder ein Bruchstück gelesen wurde, sie aber noch nicht oft genug übereinstimmt. |
| `second` | 1,5 s | Yu-Gi-Oh: Zeit für die zweite Kennung, wenn die erste feststeht. |
| `deadline` | 6,5 s | Spätestens dann wird nachgeschlagen, auch wenn der Titel nur zweimal gleich ankam. |
| `giveUp` | 30 s | Danach kommt „Nicht erkannt“ mit „Von Hand suchen“. |

```mermaid
flowchart TB
    S["ScanSnapshot"] --> D{"Titel ≥ 2 Stimmen<br/>und seit 6,5 s?"}
    D -- "ja" --> GO(["nachschlagen"])
    D -- "nein" --> G{"Spiel"}
    G -- "Yu-Gi-Oh" --> Y1{"Kartencode und Druckcode<br/>je ≥ 3 Stimmen?"}
    Y1 -- "ja" --> GO
    Y1 -- "nein" --> Y2{"einer von beiden ≥ 3?"}
    Y2 -- "ja" --> Y3{"seit erster Kennung ≥ 1,5 s?"}
    Y3 -- "ja" --> GO
    Y2 -- "nein" --> Y4{"Titel ≥ 3 Stimmen und<br/>Wartezeit um?"}
    Y4 -- "ja" --> GO
    G -- "Magic" --> M1{"Titel ≥ 3 Stimmen?"}
    M1 -- "ja" --> M2{"Sammlernummer ≥ 3 Stimmen<br/>oder Wartezeit um?"}
    M2 -- "ja" --> GO
    M1 -- "nein" --> M3{"kein Titel, aber Nummer ≥ 3<br/>und Set, seit 4,5 s?"}
    M3 -- "ja" --> GO
    G -- "unbekannt" --> U1{"Titel ≥ 3 Stimmen und<br/>Wartezeit um?"}
    U1 -- "ja" --> GO
```

„Wartezeit um“ heißt: 4,5 Sekunden seit dem ersten Titel, wenn schon eine Kennung oder ein Bruchstück eines Codes gesehen wurde, sonst 2,5 Sekunden. Die Begründungen stehen als Kommentare an den Zweigen:

- **Yu-Gi-Oh nur über den Titel.** Karten sind über den Titel allein selten eindeutig zu finden. Kam aber nach 2,5 Sekunden nichts vom Kartencode oder Druckcode an, nicht einmal ein Bruchstück, bringt weiteres Warten selten etwas.
- **Magic ohne Titel.** Ist der Titel unlesbar (verwackelt, Folie), reichen Set und Nummer nach der längeren Wartezeit. Das Motiv muss sie dann bestätigen ([Bildvergleich](motiv.md)). Das gilt nicht, solange die eben behandelte Karte noch im Bild sein kann (`withoutTitle`): Eine verlesene Nummer von ihr zeigte sonst auf eine andere Karte.
- **Obergrenze.** Bei Folie oder wenig Licht wartete der Scan sonst ohne Ende.

Drei Abkürzungen ergänzen das Tor in `_process`:

1. **Alte Magic-Karten.** Gibt es eine Karte nur in Drucken ohne Sammlernummer (bis Stronghold, Juni 1998), wartet der Scan nicht auf eine Nummer (`MagicResolver.printsWithoutNumber`).
2. **Vorab nachschlagen bei Yu-Gi-Oh.** Stehen Titel und eine der beiden Kennungen, fragt `_probe` einmal je Stand die Daten auf dem Gerät. Bestimmen sie die Karte schon sicher, entfällt das Warten auf die zweite Kennung.
3. **Wiederholen statt aufgeben.** Liegt die Karte seit 6,5 Sekunden im Rahmen, schlägt der Scan mit dem nach, was bis dahin gelesen ist, auch mit nichts (dann sucht das Motiv), und danach still wieder alle 6,5 Sekunden. Sicher wird daraus nur, was auch sonst sicher wäre. Erst nach 30 Sekunden kommt „Nicht erkannt“.

## Diagnose

Der Scan lässt sich mit `--dart-define=SCAN_DIAG=true` bauen. Dann schreibt er alle zwei Sekunden Messwerte mit: Bildgröße, gelesene Zeilen, gelieferte und gelesene Bilder je Sekunde, Zoom und die Merkmale des letzten Bildes. Auf dem iPhone gehen sie in die Fehlerausgabe, unter Android ins Geräteprotokoll. Für den Alltag genügt das Scan-Protokoll in den Einstellungen ([Kamera, Tempo und Akku](kamera.md#scan-protokoll)).
