# Mehrere Karten

Neben dem Einzelscan gibt es die Seite „Mehrere Karten“: ein Foto mit vielen Karten, etwa einer Binderseite. Der Einzelscan hat Vorrang, das Foto ist die Ergänzung. Der Schalter dafür steht in den Einstellungen und ist in der Vorgabe aus (`README.de.md`, Abschnitt „Einstellungen, Scan“).

Die Logik steht in [`multi_scan.dart`](../referenz/code/scan.md#multi-scan-dart), die Seite in [`multi_scan_screen.dart`](../referenz/code/scan.md#multi-scan-screen-dart), der Schwenk in [`sweep.dart`](../referenz/code/scan.md#sweep-dart).

## Vom Foto zu den Karten

```mermaid
flowchart TB
    F["Foto, höchstens 8064 Bildpunkte Kantenlänge"] --> H{"mehr als 20 Megapixel?"}
    H -- "ja" --> HALB["Umrisse und Text auf halber Größe suchen"]
    H -- "nein" --> GANZ["auf voller Größe suchen"]
    HALB --> PAR
    GANZ --> PAR
    subgraph PAR["zur selben Zeit"]
        direction LR
        O["CardOutline (Isolate)<br/>Karten an ihren Umrissen"]
        T["CardFinder<br/>Karten am Text des ganzen Fotos"]
    end
    PAR --> PL["_plan: Umriss und Text zusammenführen"]
    PL --> J1["Karte mit Umriss:<br/>CardWarp zieht sie gerade"]
    PL --> J2["Karte nur mit Text:<br/>im Foto selbst lesen"]
    J1 --> L["lesen wie im Einzelscan:<br/>ganze Karte, dann unterer Teil vergrößert"]
    J2 --> L
    L --> R["je Karte: ScanResolve.withArt"]
    R --> LISTE["Liste: sichere abgehakt,<br/>übrige mit Auswahl"]
```

### Karten finden

Die Karten werden auf zwei Wegen gefunden, weil keiner allein reicht:

- **Umrisse.** [`CardOutline`](../referenz/code/scan.md#card-outline-dart) sucht gerade Kanten, paart gegenüberliegende Seiten, ergänzt fehlende Seiten über das Kartenformat und legt jede Seite genau auf die Kante. Es liest dabei keinen Text. Der Kopfkommentar der Datei nennt die Bauweise: reines Dart ohne Flutter, damit es im Isolate und in Tests auf dem Rechner läuft und auf iPhone und Android dasselbe findet.
- **Text.** `CardFinder` findet Karten an ihren Zeilen, wie im Einzelscan.

`_plan` führt beide zusammen. Umriss und Text an derselben Stelle sind eine Karte, die über den Umriss gelesen wird. Widersprechen sie sich oder deckt ein Umriss zwei Textkarten, wird der Umriss an der Textkarte neu gesucht. Ein Umriss ohne Text wird gelesen, wie er liegt, und notfalls gedreht. Höchstens 20 Karten je Foto werden gelesen (`maxCards`).

### Karten gerade ziehen

[`CardWarp`](../referenz/code/scan.md#card-warp-dart) zeichnet eine Karte aus dem Foto aufrecht und entzerrt neu. `Homography` ist die projektive Abbildung vom Einheitsquadrat der Karte auf ihre vier Ecken im Foto. Geraden bleiben dabei Geraden, deshalb hebt sie Drehung und Schrägsicht auf. So gehen auch schräg fotografierte und gedrehte Karten.

Liegt eine Karte nicht sicher aufrecht und ist wenig zu lesen, wird sie auch auf dem Kopf gelesen. Die ergiebigere Lesung zählt.

### Auflösung

| Konstante | Wert | Bedeutung |
| --- | --- | --- |
| `maxSide` | 8064 | Größte Kantenlänge, mit der ein Foto gelesen wird: die Größe eines Fotos mit 48 Megapixeln. Entpackt belegt es rund 190 MB. |
| `halfAbove` | 20 Millionen Bildpunkte | Ab hier werden Umrisse und Text des ganzen Fotos auf halber Größe gesucht. Gelesen wird jede Karte danach aus dem vollen Foto. |

Die Begründung für das Halbieren steht im Code: Der ersten Texterkennung bringen mehr Bildpunkte nichts, weil sie das Bild selbst verkleinert, und die Umrisse kosten nur Zeit. Der Gewinn der vollen Auflösung liegt beim einzelnen Lesen: Der Druckcode einer Karte ist im Foto mit 48 Megapixeln doppelt so hoch wie mit 12. Fotos in dieser Größe gibt es nur auf dem iPhone ([Android und iOS](../architektur/plattform.md#foto-in-voller-auflosung)).

### Entscheiden

Jede Karte wird nachgeschlagen wie im Einzelscan, mit Bildvergleich (`ScanResolve.withArt`). Es gilt dieselbe Regel: Ohne Rückfrage übernommen wird nur, was zwei unabhängige Belege hat. Der Kommentar an `MultiScanScreen` hält fest, dass nichts vorbelegt übernommen wird.

Zwei Hilfen gibt es nur hier, beide führen nie zu einer Übernahme ohne Rückfrage:

- **Die Nachbarn helfen.** Ließ sich der Titel einer Magic-Karte nicht finden, zählen nur die Karten der Sets, aus denen die anderen Karten der Seite stammen (`resolveInSets`).
- **Das andere Spiel.** Ein Foto liest beide Spiele. Zeigt die Kennung einer Karte das falsche Spiel an, kennt das andere sie vielleicht unter genau diesem Titel (`byTitleInOtherGame`).

`README.de.md` nennt eine Messung an zehn zusammengesetzten Testfotos mit 4 bis 16 Karten (`integration_test/mehrfach_test.dart`): Keine Karte wurde falsch übernommen. Bei neun Karten im Foto mit 12 Megapixeln waren 5 bis 6 ohne Rückfrage richtig, die übrigen standen zur Auswahl.

## Selbst auslösen

[`SteadyShot`](../referenz/code/scan.md#steady-shot-dart) löst von selbst aus, wenn das Bild etwas zeigt und eine Weile ruhig ist. Nach einem Foto löst es erst wieder aus, wenn sich das Bild deutlich davon unterscheidet. Gemessen wird an einem groben Raster aus 16 × 12 gemittelten Blöcken (`LumaGrid`), das fast nichts kostet.

Wird dieselbe Seite doch noch einmal fotografiert, fängt die Seite selbst das ab: Gleiche Karten wie auf dem Foto davor werden nicht abgehakt.

## Schwenk

Auf dem Foto einer ganzen Seite ist der Druckcode oft zu klein. Nach dem Foto bleibt die Kamera deshalb an. Fährt das Handy nah über die Karten, liest jedes Bild des Schwenks die Karten darin wie ein kleines Foto.

```mermaid
flowchart TB
    B["Bild des Schwenks"] --> S["Karte gelesen, Druck belegt<br/>(Druckcode und Titel oder Kartencode)"]
    S --> SI["Sichtung"]
    SI --> Q{"Welche Karte der Seite<br/>ist gemeint?"}
    Q -- "Karte liegt nur einmal auf der Seite" --> OK["Druck gilt für diese Karte"]
    Q -- "Karte liegt mehrfach da" --> N{"Nachbarkarte im selben Bild<br/>verrät die Stelle?"}
    N -- "ja" --> OK
    N -- "nein" --> V["Druck rückt in der Auswahl<br/>nur nach vorn"]
```

Die Regeln des Schwenks, aus den Kommentaren in `sweep.dart` und aus `README.de.md`:

- Ein gelesener Druck gilt nur, wenn er belegt ist, alle Bilder denselben Druck zeigten und keine andere Karte der Seite dieselbe sein könnte. Sonst rückt er in der Auswahl nur nach vorn.
- Liegt dieselbe Karte mehrfach auf der Seite, weiß die App nicht, welches Exemplar im Bild war. Liegt im selben Bild aber eine andere Karte, deren Titel genau zu einer Karte der Seite passt, verrät ihr Abstand die Stelle: höchstens 0,45 Kartenbreiten daneben, jedes andere Exemplar mindestens 0,75. Widersprechen sich zwei Nachbarn, zählt die Sichtung für keines.
- Von mehreren Bildern kurz nacheinander wird das schärfste gelesen (`frameSharpness`), und der Schwenk stellt auf die Stelle mit der kleinen Schrift scharf.
- Ein Titel, dessen Anfang unter der Hülle liegt oder dessen Ende abgeschnitten ist, zählt, wenn er mindestens acht Zeichen und die Hälfte des Namens umfasst (`titlePart`).

## Nur den Druckcode fotografieren

Für eine Yu-Gi-Oh-Karte, deren Version offen ist, gibt es einen dritten Weg: [`PrintCodeScreen`](../referenz/code/scan.md#print-code-screen-dart) fotografiert nah nur den Druckcode. Gelesen wird mit den Drucken der Karte als Vorgabe. Ein Code mit einem Lesefehler trifft so trotzdem, ein fremder Text nicht.
