# Nachschlagen

Dieser Schritt macht aus einem `ScanSnapshot` ein `ScanResult`: die Karte mit ihren möglichen Versionen und der Aussage, wie sicher das ist. Zuständig sind `CardLookup` und je Spiel ein Resolver, alle in [`lib/data/`](../referenz/code/data.md).

## Einstieg

`CardLookup.resolve(snapshot)` in [`card_lookup.dart`](../referenz/code/data.md#card-lookup-dart) ist der eine Einstieg.

- **Zwischenspeicher.** Gleicher Schlüssel, gleiches Ergebnis: Alles, wovon das Nachschlagen abhängt, geht in den Schlüssel ein, auch einmal gelesene Druckcodes und Bruchstücke, weil dieselbe Karte mit ihnen ein genaueres Ergebnis bekommen kann. Gemerkt werden nur Ergebnisse mit `sicher` oder `auswahl`, höchstens 500. Nach neuen Kartendaten wird der Speicher verworfen (`clearCache`).
- **Spiel.** Steht das Spiel fest, geht es an `MagicResolver` oder `YgoResolver`. Ist es offen, ergibt der Titel das Spiel: Kennen nur die Yu-Gi-Oh-Daten auf dem Gerät einen der gelesenen Titel genau, wird dort gesucht. Sonst sucht die App erst bei Magic nach dem genauen Namen und danach bei Yu-Gi-Oh.

Das Ergebnis:

| Feld von `ScanResult` | Bedeutung |
| --- | --- |
| `confidence` | `sicher`, `auswahl`, `unsicher` oder `nichtGefunden` |
| `candidates` | Die möglichen Versionen als `CardCandidate`, die wahrscheinlichste zuerst |
| `summary` | Ein Satz für den Nutzer, was erkannt wurde und was offen ist |
| `steps` | Die Schritte der Zuordnung zum Nachlesen im Scan-Protokoll |
| `needsSecondProof` | Version und Set stehen fest, es fehlt aber ein zweiter Beleg für die Karte |
| `firstFits` | Der erste Vorschlag passt deutlich am besten zum gelesenen Druckcode und ist in der Auswahl vorgewählt |
| `requests` | Zahl der Netzabrufe für diesen Scan |

`needsSecondProof` ist die Brücke zum nächsten Schritt: Nur wenn es gesetzt ist, darf der [Bildvergleich](motiv.md) aus einer Auswahl ein sicheres Ergebnis machen.

## Lokal zuerst

Beide Resolver suchen zuerst in den Kartendaten auf dem Gerät und fragen nur online, was dort fehlt. Mit geladenen Daten braucht der Scan für englische Magic-Karten und für Yu-Gi-Oh keinen Netzabruf (Kommentar an `DataPackage` in `card_data.dart`). Scheitert ein Abruf am Netz, kostet das nur diesen einen Weg und nicht die ganze Suche.

Was online gefunden wird, merkt sich die App. Nennt Scryfall zum Beispiel den deutschen Namen zu einem Druck, wird er gespeichert, und beim nächsten Mal geht es ohne Netz.

## Magic

Der Grundsatz steht am Kopf von [`MagicResolver`](../referenz/code/data.md#magic-resolver-dart): Der Name, deutsch oder englisch, bestimmt nur die Karte. Der Druck wird unter den englischen Drucken über Sammlernummer, Gesamtzahl und Jahr gesucht, weil deutsche Drucke bei Scryfall lückenhaft sind und fast nie eine Cardmarket-Nummer tragen.

```mermaid
flowchart TB
    S["Snapshot"] --> A{"Set-Kürzel und<br/>Sammlernummer gelesen?"}
    A -- "ja" --> B["Druck direkt über Set + Nummer"]
    B --> C{"Titel passt zum Druck?<br/>(englisch oder deutsch aus den Daten)"}
    C -- "ja" --> D{"Fassungen mit<br/>gleicher Nummer?"}
    D -- "nein" --> OK(["sicher"])
    D -- "ja oder unbekannt" --> AUS(["Auswahl"])
    C -- "kein Titel / nicht prüfbar" --> P(["Auswahl, zweiter Beleg fehlt"])
    C -- "Widerspruch" --> UNS(["unsicher"])
    A -- "nein" --> E["Karte über den Titel"]
    E --> F["Druck über Nummer,<br/>Gesamtzahl und Jahr"]
    F --> G{"genau ein Druck?"}
    G -- "ja" --> OK
    G -- "nein" --> AUS
    E -- "Titel nicht auffindbar" --> H["über Nummer, Gesamtzahl, Jahr<br/>oder im gelesenen Set: nie sicher"]
```

Wichtige Sonderfälle, jeweils mit Kommentar im Code:

- **Neue und alte Karten.** Neue Karten tragen Set-Kürzel und Nummer, das führt direkt zum Druck. Alte Karten werden erst über den Namen und dann über Nummer, Gesamtzahl und Jahr gefunden.
- **Das Set-Kürzel muss nicht dreimal gleich ankommen.** Es ist klein und kommt oft nur ein- oder zweimal gleich an. Führt genau eines der gelesenen Kürzel mit der Nummer zu einem Druck, dessen Name zum Titel passt, gilt es als gelesen: Dann stimmen drei Merkmale überein. Passen zwei gelesene Kürzel, entscheidet keines.
- **Fassungen mit gleicher Nummer.** Prerelease- und Promo-Pack-Karten, The List und Mystery Booster tragen dieselbe Zeile wie die normale Karte und sind bei Cardmarket eigene Produkte. Die Kamera kann sie nicht unterscheiden, sie stehen immer mit zur Wahl (`_reprintSets`).
- **Spielsteine.** Ein T vor der Nummer zeigt auf das Spielstein-Set, dessen Nummern sich mit denen des Sets überschneiden.
- **Deutsche Karten.** Kennen die Daten den deutschen Namen, bestätigt er die Karte genauso wie der englische. Kennen sie ihn nicht, fragt die App Scryfall nach genau diesem Druck. Ohne Netz bleibt es bei der Rückfrage.
- **Ähnliche Titel.** `_localNear` findet eine Karte, deren Name dem gelesenen Titel bis auf Lesefehler gleicht. Sicher gilt das nur, wenn sich die Namen allein in Zeichen unterscheiden, die die Texterkennung verwechselt (I und l, O und 0), und genau eine Karte so heißt. Bei ein bis drei abweichenden Zeichen fragt die App nach.
- **Lange Listen.** Der Scan begnügt sich mit höchstens 40 Versionen (`maxCandidates`).

## Yu-Gi-Oh

[`YgoResolver`](../referenz/code/data.md#ygo-resolver-dart) hat drei Wege zur Karte und nutzt, was davon gelesen wurde.

| Weg | Was er bestimmt |
| --- | --- |
| Kartencode (achtstellig) | die Karte, nicht den Druck |
| Druckcode | die Karte und ihren Druck |
| Titel | die Karte, wenn er so in den Daten steht |

```mermaid
flowchart TB
    S["Snapshot"] --> K{"Kartencode bekannt?"}
    K -- "ja" --> K1["Karte steht fest"]
    K1 --> K2{"Druckcode oder Bruchstück<br/>passt zu einem Druck dieser Karte?"}
    K2 -- "ja" --> CM["Cardmarket-Produkte<br/>im Set suchen"]
    K2 -- "nein" --> K3{"Karte nur in einem Set?"}
    K3 -- "ja, mit Titel oder Bruchstück" --> CM
    K3 -- "nein" --> AUS(["Auswahl der Drucke"])
    K -- "nein" --> D{"Druckcode führt zu einer Karte?"}
    D -- "ja" --> D1{"Titel widerspricht klar?"}
    D1 -- "ja" --> T["Der Titel gilt,<br/>der Code war verlesen"]
    D1 -- "nein" --> CM
    D -- "nein" --> T2["Titel in den Daten suchen"]
    T --> AUS
    T2 --> AUS
    CM --> P{"Produkte in der Erweiterung"}
    P -- "eines" --> OK(["sicher, wenn zwei Belege"])
    P -- "mehrere" --> PR(["günstigstes gilt,<br/>oder Auswahl der Seltenheit"])
```

Die Regeln, die den Code prägen:

- **Ein unbekannter Code ist meist verlesen.** Kennen die Daten auf dem Gerät den gelesenen Titel, wird ein unbekannter Kartencode oder Druckcode nicht online nachgefragt.
- **Ein Druckcode zählt auch mit weniger Stimmen, wenn die Karte feststeht.** Passt ein gelesener Druckcode zu einem Druck genau dieser Karte, gilt er: Ein Lesefehler ergäbe kaum zufällig den Code eines anderen Drucks derselben Karte.
- **Bruchstücke zeigen auf den Druck.** Beginnt eine Zeile mit dem Set-Kürzel genau eines Drucks dieser Karte und passen ihre Ziffern zu dessen Nummer („MAMS O6“ für MAMS-DE016), steht das Set trotzdem fest.
- **Ein Lesefehler im Druckcode.** Passt genau ein bekannter Code mit derselben Nummer („AMS-DE028“ statt MAMS-DE028), wird er vorgeschlagen. Unterscheidet er sich nur in gleich aussehenden Zeichen, gilt er als gelesen.
- **Abstimmung der Bruchstücke.** Führen weder Kartencode noch Druckcode noch Titel zu einer Karte, stimmen gelesene Druckcodes und Bruchstücke ab. Liegt eine Karte mit mindestens zwei Stimmen vorn, wird sie vorgeschlagen, nie ohne Rückfrage.
- **Titel schlägt Code.** Führt der Druckcode zu einer Karte, der Titel aber eindeutig zu einer anderen, ist der Code verlesen. Der Titel gilt, und die App fragt nach. Ähnliche Namen oder ein abgeschnittener Titel lassen den Code gelten.
- **Schreibweisen des Titels.** Steht genau eine der gelesenen Schreibweisen wörtlich so in den Daten, gilt sie, auch wenn eine andere häufiger gelesen wurde. Nennen zwei Schreibweisen verschiedene Karten, bleibt es eine Rückfrage.

Vom Druck zum Cardmarket-Produkt führt der Weg über die Erweiterung ([Kartendaten](../daten/kartendaten.md#zuordnung-zu-cardmarket)).

## Sonderwege

| Funktion | Zweck |
| --- | --- |
| `MagicResolver.resolveInSets` | Mehrfach-Scan: Ließ sich der Titel nicht finden, zählen nur die Karten der Sets, aus denen die anderen Karten der Seite stammen. Nie ohne Rückfrage. |
| `ScanResolve.byTitleInOtherGame` | Mehrfach-Scan: Zeigt die Kennung das falsche Spiel an, kennt das andere die Karte vielleicht unter genau diesem Titel. Nie ohne Rückfrage. |
| `ScanResolve.byArt` | Weder Titel noch Kennung führten zu einer Karte: Das Motiv sucht sie unter allen Karten ([Bildvergleich](motiv.md#bild-hash)). Nur als Rückfrage. |
| Suche von Hand | [`manual_search_screen.dart`](../referenz/code/scan.md#manual-search-screen-dart): Vorschläge aus den Kartendaten beim Tippen, deutsch und englisch, auch mit Tippfehlern. |
