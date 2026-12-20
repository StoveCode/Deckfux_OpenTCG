# Lesen

Dieser Schritt macht aus einem Kamerabild eine `FrameReading`: die Merkmale, die in diesem einen Bild lesbar waren. Er läuft für jedes ausgewertete Bild in `ScanScreen._process` in [`scan_screen.dart`](../referenz/code/scan.md#scan-screen-dart).

```mermaid
flowchart TB
    B["Kamerabild"] --> P["TextRecognitionService.prepare<br/>Helligkeit steht sofort bereit"]
    P --> E{"Lag im vorigen Bild<br/>eine Karte im Rahmen?"}
    E -- "nein" --> D1["Durchgang 1: ganzes Bild"]
    E -- "ja" --> PAR["beide Durchgänge gleichzeitig"]
    PAR --> D1b["Durchgang 1: Karte mit Rand<br/>(Magic: nur oberer Teil)"]
    PAR --> D2b["Durchgang 2: unterer Kartenteil,<br/>vergrößert und aufbereitet"]
    D1 --> T["CardTrack: Wo liegt die Karte?"]
    D1b --> T
    T --> F["FrameMapper.linesInFrame<br/>Zeilen auf die Karte beziehen"]
    F --> S["SignalParser.parse"]
    S --> W{"kleine Schrift<br/>noch nötig?"}
    W -- "ja" --> D2["Durchgang 2: unterer Kartenteil"]
    D2 --> FR["FinePrint.read<br/>beide Durchgänge zusammenführen"]
    D2b --> FR
    W -- "nein" --> R["FrameReading"]
    FR --> R
```

## Texterkennung

[`TextRecognitionService`](../referenz/code/scan.md#text-recognition-service-dart) kapselt Google ML Kit (lateinische Schrift). Der Scan ruft es über einen eigenen nativen Kanal mit zwei Erkennern auf, einem je Durchgang ([Android und iOS](../architektur/plattform.md#texterkennung-direkt)). Das Ergebnis sind `RawLine`: Textzeilen mit ihrem Rechteck in Bildpunkten des aufrecht stehenden Bildes.

Unterschiede zwischen den Systemen enden hier. Android liefert NV21 mit einer Drehung, iOS aufrechtes BGRA. Alles danach arbeitet mit aufrechten Koordinaten.

## Zwei Durchgänge

Der Kommentar an [`FinePrint`](../referenz/code/scan.md#fine-print-dart) nennt das Problem: Die kleine Schrift geht im ganzen Kamerabild oft verloren, weil die Texterkennung das Bild vor dem Suchen nach Text verkleinert. Deshalb wird der untere Teil der Karte ein zweites Mal gelesen, als Ausschnitt und vergrößert.

| | Durchgang 1 | Durchgang 2 |
| --- | --- | --- |
| Liest | das ganze Bild, oder die Karte mit Rand (`FinePrint.around`) | den unteren Teil der Karte (`FinePrint.part`: ab 60 % der Kartenhöhe, mit Zugabe) |
| Liefert | Titel, Typzeile, Kartentext, oft auch Kennungen | Sammlernummer und Set-Kürzel, Druckcode und Kartencode |
| Aufbereitung | keine | Vergrößerung, je nach Karte Kontrast, Schärfen oder nur der Streifen (`PrintCodeBoost`) |

Liegt schon eine Karte im Rahmen, laufen beide Durchgänge gleichzeitig. Zwei Feinheiten stehen als Kommentar in `_process`:

- **Magic:** Der erste Durchgang liest dann nur den Teil über der kleinen Schrift (`FinePrint.above`), also Titel und Typzeile. Den Kartentext läsen sonst beide, und er ist das meiste an der Arbeit. Kommt drei Bilder in Folge keine Sammlernummer an, liest der erste Durchgang wieder das ganze Bild.
- **Yu-Gi-Oh:** Der erste Durchgang liest die ganze Karte, weil den Druckcode unter dem Bild oft nur er liest (laut Kommentar an den Testfotos 46 von 56 gegen 32 von 56).

`FinePrint.read` führt beide zusammen: Der Titel kommt aus dem ganzen Bild. Für die kleine Schrift gilt der Ausschnitt, und nur was er nicht hergibt, kommt aus dem ganzen Bild.

### Aufbereitung der kleinen Schrift

[`PrintCodeBoost`](../referenz/code/scan.md#print-code-boost-dart) bereitet den Ausschnitt vor dem Lesen auf. Es gibt fünf Varianten (`Boost`):

| Variante | Wirkung |
| --- | --- |
| `none` | nur weich vergrößert |
| `contrast` | Helligkeit auf den ganzen Bereich gestreckt (1. bis 99. Perzentil) |
| `sharpen` | Kanten geschärft (Unscharf maskieren) |
| `contrastSharpen` | beides |
| `codeStrip` | nur der Streifen mit dem Druckcode, stark vergrößert, Kontrast gestreckt |

Welche hilft, hängt von Karte, Folie und Licht ab. `BoostChooser` wählt je Spiel: Er bleibt bei der Variante, mit der Druckcode oder Sammlernummer zuletzt gelesen wurde, und merkt sie sich über den Neustart. Kommt der Code mehrere Bilder in Folge nicht, probiert er die nächste. Wer will, stellt die Lesbarkeit von Hand ein (`ReadTuning`).

## Wo liegt die Karte

Niemand hält die Karte genau in den Rahmen. [`CardFinder`](../referenz/code/scan.md#card-finder-dart) findet sie deshalb an ihrem Text: Titel, Typzeile, Angriffswerte und Fußzeile stehen auf jeder Karte an festen Stellen. Aus Paaren solcher Zeilen (Titel oben, eine erkennbare Zeile weiter unten) rechnet er Lage und Größe und verwirft, was nicht passt.

`CardTrack` merkt sich im Einzelscan, wo die Karte zuletzt lag. Ist sie am Text zu finden, wird sie dort gelesen, wo sie wirklich liegt, auch kleiner, größer oder verschoben. Sonst gilt der Rahmen. Danach richten sich die Ausschnitte beider Durchgänge und später der Bildvergleich.

`README.de.md` nennt dazu eine Messung im iPhone-Simulator an 128 Bildern (16 Testfotos in acht Lagen): Name richtig in 91 statt 54 Bildern, Kennung richtig in 75 statt 67, bei unveränderter Zeit je Bild.

`FrameMapper.linesInFrame` rechnet die Zeilen danach auf die Karte um. Aus `RawLine` in Bildpunkten wird `OcrLine` in Anteilen der Karte: (0, 0) ist ihre linke obere Ecke, (1, 1) die rechte untere. Text außerhalb fällt weg.

## Merkmale herauslesen

[`SignalParser.parse`](../referenz/code/scan.md#signal-parser-dart) wertet die Zeilen eines Bildes aus und liefert eine `FrameReading`. Weil die Zeilen auf die Karte bezogen sind, kann er nach der Lage urteilen: Ein Titel steht oben und beginnt links, die Fußzeile steht bei etwa 95 % der Kartenhöhe.

Der Parser ist auf die Fehler der Texterkennung eingestellt. Beispiele aus den Kommentaren:

- **Gleich aussehende Zeichen.** In kleiner Schrift gleichen sich O und 0, S und 5, I und 1, B und 8. `ygoCodeShape` setzt sie gleich: „RAOS-DE018“ ist RA05-DE018.
- **Typzeile statt Titel.** Ist der Titel einer Yu-Gi-Oh-Karte unlesbar (Gold- oder Silberfolie), wäre die Typzeile „[ZAUBERKARTE]“ die oberste Zeile. Sie steht aber in der rechten Hälfte, ein Titel beginnt links.
- **Set-Zeile bei Magic.** Der kleine Punkt zwischen Set- und Sprachkürzel fehlt oft oder wird zu einem anderen Zeichen. Das lockere Muster gilt nur am Anfang der Zeile und nur in Großbuchstaben, damit Kartentext nicht als Set gilt.
- **Auflage ist kein Druckcode.** „1. AUFLAGE“ neben dem Kartencode kommt auch verlesen an und zählt nie als Druckcode.

Zeilen, die wie ein Druckcode beginnen, aber nicht als solcher lesbar waren („MAMS O6“ statt MAMS-DE016), gehen als Bruchstücke in `ygoCodeLines` mit. Für sich zählen sie nicht. Kennt der Kartencode die Karte, zeigt so eine Zeile aber trotzdem auf den Druck ([Nachschlagen](nachschlagen.md#yu-gi-oh)).

### Spiel erkennen

Mit `forced` ist das Spiel vorgegeben. Sonst erkennt der Parser es an den Merkmalen. Im Modus „Auto“ bekommt er als `hint` das Spiel, das die Bilder davor ergaben. Verrät ein Bild allein das Spiel nicht, liefert es trotzdem, was zu ihm gehört, stimmt aber über das Spiel nicht mit ab.

## Wann die Karte weg ist

Bleiben die Bilder leer, gilt die Karte als weg: nach vier leeren Bildern, oder nach zweien, wenn seit dem letzten Lesen schon 400 ms vergangen sind. Dann setzt der Scan die Abstimmung zurück, und eine andere Karte wird sofort neu gelesen.

Die eben behandelte Karte bleibt unterdrückt, solange sie im Rahmen liegt. Was von ihr gelesen wird, gehört nicht zur nächsten Karte. Dieselbe Karte zählt erst wieder, wenn der Rahmen eine Weile leer war, weil beim Wackeln das Bild nur kurz verschwimmt.
