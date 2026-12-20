# Bildvergleich

Der Text bestimmt die Karte. Das Bild hilft dort, wo der Text nicht reicht: Es ordnet mehrere Versionen, prüft einen einzelnen Treffer gegen und liefert in bestimmten Fällen den zweiten Beleg. Der Grundsatz steht am Kopf von [`ArtDecision`](../referenz/code/scan.md#art-decision-dart): Der Bildvergleich ist nie der einzige Beleg. Er zählt nur zusammen mit gelesenen Merkmalen.

Es gibt zwei verschiedene Verfahren:

| | Bildvergleich | Bild-Hash |
| --- | --- | --- |
| Frage | Wie gut passt das Kamerabild zur Abbildung **dieser** Treffer? | Welche Karte unter **allen** zeigt dieses Motiv? |
| Braucht | die Abbildungen der Treffer (je rund 15 KB, werden geladen und bleiben auf dem Gerät) | die Hash-Datei des Spiels vom GitHub-Release `kartenhashes` |
| Klassen | `ArtCompare`, `ArtMatcher`, `ArtDecision` | `ArtHash`, `ArtHashIndex`, `ScanResolve.artHit` |
| Kann „sicher“ ergeben | ja, als zweiter Beleg | nur als zweiter Beleg zu einer Kennung, allein nie |

## Ablauf

`ScanResolve.withArt` in [`scan_resolve.dart`](../referenz/code/scan.md#scan-resolve-dart) führt Nachschlagen und Bild zusammen. Einzelscan und Mehrfach-Scan entscheiden damit auf demselben Weg.

```mermaid
flowchart TB
    R["CardLookup.resolve"] --> N{"gefunden?"}
    N -- "nein" --> H1["byArt: Bild-Hash unter allen Karten"] --> Q(["nur Rückfrage"])
    N -- "ja" --> M{"mehrere Versionen?"}
    M -- "ja" --> RK["ArtMatcher.rank + ArtDecision.ranked<br/>nach Motiv ordnen"]
    RK --> PRE["Datumsstempel gelesen?<br/>Prerelease-Fassung nach vorn"]
    M -- "nein" --> W{"Gegenprüfung nötig?<br/>(wantsSingle)"}
    W -- "ja" --> SG["ArtDecision.single"]
    SG --> P{"zweiter Beleg<br/>fehlt noch?"}
    W -- "nein" --> E(["Ergebnis"])
    P -- "ja" --> HS["byHash: findet der Bild-Hash<br/>genau diese Karte?"]
    HS --> P2{"fehlt noch?<br/>(Yu-Gi-Oh)"}
    P2 -- "ja" --> TX["byText: passt der gelesene<br/>Kartentext zu dieser Karte?"]
    P -- "nein" --> E
    P2 -- "nein" --> E
    TX --> E
    PRE --> E
```

## Bildvergleich

[`ArtCompare`](../referenz/code/scan.md#art-match-dart) vergleicht die Karte im Kamerabild mit der Abbildung eines Treffers: das Motiv und, schwächer gewichtet, die ganze Karte. Das trennt verschiedene Motive und Rahmen derselben Karte. Beide Bilder werden zu kleinen Helligkeitsbildern (`GrayThumb`), auf Mittelwert 0 und Länge 1 gebracht. So spielt es keine Rolle, ob das Foto heller oder kontrastärmer ist als die Vorlage. Das Ergebnis ist eine Übereinstimmung zwischen −1 und 1.

Der Vergleich setzt dort an, wo die Karte laut ihrem Text liegt (`AutoZoom.locate`), nicht am Rahmen.

### Schwellen

Die Schwellen stehen in [`ArtMatcher`](../referenz/code/scan.md#art-matcher-dart):

| Konstante | Wert | Bedeutung |
| --- | --- | --- |
| `confident` | 0,45 | Ab hier gilt der beste Treffer als erkannt. |
| `strong` | 0,65 | Ab hier zeigt die Karte das Motiv so deutlich, dass der Bildvergleich als eigener Beleg zählt. |
| `mismatch` | 0,30 | Darunter gilt das Motiv im Bild nicht als das des Treffers. |
| `sameArtMargin` | 0,10 | Treffer innerhalb dieses Abstands zum besten gelten als dasselbe Motiv. |
| `maxImages` | 60 | Mehr Abbildungen lädt ein einzelner Scan nicht nach. |

Der Kommentar an `mismatch` nennt die Messung dahinter: An den Testfotos mit absichtlich verschobenem und zu groß oder zu klein gehaltenem Rahmen liegt das richtige Motiv einer Magic-Karte zwischen 0,71 und 0,93, ein anderes zwischen 0,12 und 0,15.

### Mehrere Versionen ordnen

`ArtMatcher.rank` liefert eine Rangfolge (`ArtRanking`), `ArtDecision.ranked` wertet sie aus. Eine Version gilt als erkannt, wenn die Rangfolge entscheidend ist (`decisive`):

- zu **jedem** Treffer lag ein Vergleichsbild vor (ein Treffer ohne Bild könnte dasselbe Motiv zeigen),
- genau **eine** Version zeigt das beste Motiv (`sameArt == 1`),
- und entweder ist das Motiv stark (ab 0,65) mit mindestens 0,35 Abstand zum nächsten anderen, oder etwas schwächer (ab 0,55) mit mindestens 0,5 Abstand.

Lange Trefferlisten sind gekürzt. Dann kann die richtige Version fehlen, und ein einzelnes passendes Motiv beweist nichts.

Was der Vergleich nicht kann, bleibt eine Auswahl: Nachdrucke mit gleichem Motiv und die Seltenheit bei Yu-Gi-Oh (gleiches Bild, andere Folie).

### Einen einzelnen Treffer prüfen

`ArtDecision.single` kennt drei Fälle:

| Ausgangslage | Bild zeigt | Ergebnis |
| --- | --- | --- |
| sicher erkannt | deutlich ein anderes Motiv | Es wird nachgefragt. So fällt eine falsch gelesene Nummer auf, die zufällig zu einer anderen Fassung derselben Karte führt. |
| über eine Kennung gefunden, zweiter Beleg fehlt | deutlich das Motiv des Treffers | Das ist der zweite Beleg, das Ergebnis wird sicher. |
| beliebig | kein Vergleichsbild | Es bleibt, wie es die gelesenen Merkmale ergeben haben. |

Bei Yu-Gi-Oh wird ein sicheres Ergebnis nicht gegengeprüft (`wantsSingle`): Die Daten führen nur eine Abbildung je Karte, ein Druck mit anderem Motiv derselben Karte würde sonst zu Unrecht angezweifelt.

## Bild-Hash

[`ArtHash`](../referenz/code/scan.md#art-hash-dart) ist ein Wahrnehmungs-Hash (pHash) des Motivs mit 256 Bit. Ähnliche Bilder haben ähnliche Hashes, der Abstand ist die Zahl der unterschiedlichen Bits. Jeder Hash hat 128 gesetzte Bits, Abstände sind deshalb immer gerade.

Die Hashes aller Karten eines Spiels liegen in einer Datei, die [`ArtHashIndex`](../referenz/code/data.md#art-hash-index-dart) vom GitHub-Release lädt und alle 14 Tage erneuert. Erzeugt werden die Dateien mit `tool/kartenhashes_test.dart` ([Bauen und starten](../entwicklung/bauen.md#bild-hashes-erzeugen)). Ohne Datei arbeitet der Scan ohne Hash weiter.

| Konstante | Wert | Bedeutung |
| --- | --- | --- |
| `hashMax` | 80 | Höchster Abstand des besten Motivs, damit der Hash eine Karte vorschlägt. |
| `hashGap` | 12 | Mindestabstand der nächsten **anderen** Karte. |

Der Kommentar nennt die Prüfung vom 09.12.2026 an 474 Yu-Gi-Oh- und 38 Magic-Ausschnitten in fünf Lichtlagen: 294 und 30 Vorschläge, keiner falsch. Richtige Treffer lagen im Mittel 64 Bit vom Motiv und 24 Bit vor der nächsten anderen Karte.

Der Hash wird an zwei Stellen gebraucht:

- **`byArt`:** Weder Titel noch Kennung führten zu einer Karte. Der Hash sucht unter allen Karten und gibt die Drucke der gefundenen Karte als Rückfrage zurück, nie als sicher.
- **`byHash`:** Eine Kennung führte zu genau einer Version, der zweite Beleg fehlt, und der Bildvergleich war nicht deutlich genug. Findet der Hash unter allen Karten genau diese, ist das der zweite Beleg.

## Kartentext als Beleg

Bei Yu-Gi-Oh kann auch der gelesene Kartentext der zweite Beleg sein ([`ygo_texts.dart`](../referenz/code/data.md#ygo-texts-dart), `ArtDecision.byText`). Die Einzelheiten stehen unter [Wann ein Ergebnis sicher ist](sicher.md#kartentext-als-beleg).

## Datumsstempel

Prerelease-Karten tragen dieselbe Nummer wie die normale Karte und dazu einen Datumsstempel unten links im Motiv. Liest der Scan ihn (`ScanResolve.dateStamped`), steht die Prerelease-Fassung vorn und vorgewählt, immer als Rückfrage.
