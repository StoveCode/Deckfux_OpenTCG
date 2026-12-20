# Wann ein Ergebnis sicher ist

Diese Seite beschreibt die wichtigste fachliche Regel der App: wann der Scan eine Karte ohne Rückfrage übernimmt. Die Regel steht ausformuliert in `README.de.md`, Abschnitt „Wann der Scan ohne Rückfrage übernimmt“, und ist in den Resolvern, in `ScanResolve` und in `ArtDecision` umgesetzt.

!!! abstract "Die Regel"
    Eine Karte gilt als sicher erkannt, wenn **zwei unabhängige Belege** zu **genau einer Version** führen.

Unabhängig heißt: Die Belege stehen an verschiedenen Stellen der Karte oder stammen aus verschiedenen Verfahren. Ein Lesefehler in einem Beleg wird dann vom anderen nicht mitgetragen, sondern fällt als Widerspruch auf.

## Die vier Stufen

Jedes `ScanResult` trägt eine Stufe (`Confidence` in [`models.dart`](../referenz/code/data.md#models-dart)):

| Stufe | Bedeutung laut Code | Was der Scan tut |
| --- | --- | --- |
| `sicher` | Genau eine Version passt zu allen gelesenen Merkmalen. | Übernimmt ohne Rückfrage, wenn „Sofort übernehmen“ an ist. |
| `auswahl` | Die Karte steht fest, aber mehrere Versionen kommen in Frage. | Zeigt die Versionen zur Wahl. |
| `unsicher` | Die Merkmale passen nicht eindeutig zusammen, der Nutzer prüft. | Zeigt die Vorschläge zur Prüfung. |
| `nichtGefunden` | Nichts gefunden. | Liest weiter, später „Von Hand suchen“. |

## Welche Belege es gibt

| Beleg | Spiel | Bestimmt |
| --- | --- | --- |
| Titel, englisch oder deutsch aus den Sprachdaten | beide | die Karte |
| Set-Kürzel und Sammlernummer | Magic | den Druck |
| Sammlernummer mit Gesamtzahl | Magic | mit dem Namen den Druck |
| Kartencode | Yu-Gi-Oh | die Karte |
| Druckcode | Yu-Gi-Oh | die Karte und den Druck |
| Motiv im Kamerabild, deutlich passend | beide | bestätigt einen Treffer |
| Bild-Hash findet unter allen Karten genau diese | beide | bestätigt einen Treffer |
| gelesener Kartentext passt zu genau dieser Karte | Yu-Gi-Oh | bestätigt einen Treffer |

Die letzten drei zählen nie allein. Sie sind nur der zweite Beleg zu einer gelesenen Kennung ([Bildvergleich](motiv.md)).

## Magic

Sicher ist:

- **Set und Nummer plus Name.** Der Name darf englisch sein oder deutsch aus den Sprachdaten. Bei doppelseitigen und Abenteuer-Karten genügt der Name der gelesenen Seite.
- **Name, Nummer und Gesamtzahl**, wenn das auf genau einen Druck führt.
- **Set und Nummer plus Motiv**, in zwei Fällen: bei einer deutschen Karte ohne deutsche Sprachdaten, und wenn kein Titel lesbar war, aber die Sprache gelesen wurde.
- **Name plus Motiv**, wenn es die Karte überhaupt nur in einem Druck gibt.

Dazu gilt:

- **Das Set-Kürzel muss nicht mehrmals gleich ankommen.** Führt genau eines der gelesenen Kürzel mit Nummer und Titel zu einem Druck, gilt es. Passen zwei gelesene Kürzel, entscheidet keines.
- **Ein sicheres Ergebnis wird mit dem Bild gegengeprüft.** Zeigt das Bild deutlich ein anderes Motiv, fragt die App nach.

## Yu-Gi-Oh

Voraussetzung ist immer, dass das Set genau ein Cardmarket-Produkt der Karte führt. Sicher ist dann:

- **Kartencode plus Druckcode.**
- **Druckcode plus Name.**
- **Ohne gelesenen Druckcode nur, wenn es die Karte überhaupt nur in einem Set gibt:** Kartencode plus Titel (kleine Lesefehler erlaubt, auch nur sein Anfang), oder Kartencode plus ein Bruchstück des Druckcodes, oder der Titel allein, wenn er wörtlich so in den Daten steht.
- **Druckcode plus Motiv, Bild-Hash oder Kartentext**, wenn nur der Druckcode zu genau einer Version führte.

Dazu gilt:

- **Ein Bild genügt für den Druckcode, wenn der Kartencode die Karte kennt.** Der Druckcode ist sehr klein. Es genügt dann ein einziges Bild mit dem Code oder eine Zeile, die mit dem Set-Kürzel eines Drucks dieser Karte beginnt und deren Ziffern zu dessen Nummer passen. Die Sprache kommt in diesem Fall aus dem Kartentext.
- **Gleich aussehende Zeichen gelten als gelesen, nicht als verlesen.** O und 0, S und 5, I und 1, B und 8: „RAOS-DE018“ ist RA05-DE018.
- **Titel schlägt Code.** Führt der Druckcode zu einer Karte, der Titel aber klar zu einer anderen (kein ähnlicher Name, kein Anfang davon), ist der Code verlesen. Der Titel gilt, und die App fragt nach.
- **Ein sicheres Ergebnis wird nicht mit dem Bild gegengeprüft**, weil die Daten nur eine Abbildung je Karte führen ([Bildvergleich](motiv.md#einen-einzelnen-treffer-prufen)).

### Kartentext als Beleg

Bei wenig Licht oder Folie liest der Scan oft den Effekttext, aber nicht den Titel. [`YgoTexts.check`](../referenz/code/data.md#ygo-texts-dart) prüft dann, ob der gelesene Text zur Karte des Druckcodes gehört.

- Jedes gelesene Wort im Textfeld wiegt nach seiner Seltenheit in allen Kartentexten (`ygo_text_df`). Standardsätze zählen so kaum.
- Die Karte braucht mindestens 6 passende Wörter (`minHits`), ein Gewicht von 25 (`minScore`) und 1,25-mal so viel Gewicht wie jede andere Karte (`minLead`).
- Verglichen wird mit jeder Karte, die eines der drei seltensten gelesenen Wörter enthält. Unter diesen ist immer die Karte, die wirklich im Bild liegt, weil die Wörter von ihr stammen. So fällt ein verlesener Druckcode auf, der zu einer anderen Karte führt.
- Wurde im Textfeld fast nichts gelesen, sagt der Text nichts, weder dafür noch dagegen.

## Was immer eine Auswahl bleibt

Manches kann die Kamera grundsätzlich nicht entscheiden. Dann bleibt es bei der Auswahl, gleich wie gut gelesen wurde:

- **Seltenheit bei Yu-Gi-Oh.** Sie steht nicht auf der Karte, und welches Cardmarket-Produkt welche Seltenheit ist, steht nur auf der Webseite von Cardmarket und in keiner Datei. Führt Cardmarket in einem Druck mehrere Produkte, gilt das günstigste, und sein Preis ist der Wert der Karte. Mit der Einstellung „Seltenheit abfragen“ (Vorgabe: aus) fragt die App nach dem Scan nach der Seltenheit des Exemplars.
- **Fassungen mit derselben gedruckten Nummer.** Prerelease- und Promo-Pack-Karten (nur ein Stempel im Bild unterscheidet sie), The List, Mystery Booster.
- **Nachdrucke mit gleichem Motiv**, wenn die Nummer nicht lesbar ist. Das gelesene Copyright-Jahr engt die Auswahl ein, macht aber keinen Druck sicher.
- **Karten in anderen Sprachen als Deutsch und Englisch**, wenn der Titel nicht gegenzuprüfen ist.
- **Foil oder nicht.** Die Kamera unterscheidet das nicht. Mit „Foil abfragen“ fragt die App nach dem Scan, wenn es den Druck in beiden Ausführungen gibt.

## Was nie sicher wird

Diese Wege liefern immer nur eine Rückfrage, auch bei eindeutigem Treffer:

- ein Treffer allein über den Bild-Hash (`byArt`),
- ein Treffer über Nummer, Gesamtzahl und Jahr ohne Namen,
- ein Titel, der nur im Vergleich mit den Karten eines Sets gefunden wurde (`resolveInSets`),
- ein Titel, der im anderen Spiel gefunden wurde (`byTitleInOtherGame`),
- abgestimmte Bruchstücke von Druckcodes,
- ein Titel mit ein bis drei abweichenden Zeichen.

## Wer die Regel ändert

Die Regel ist über mehrere Dateien verteilt, weil jeder Beleg an anderer Stelle entsteht. Eine Änderung braucht deshalb Tests auf mehreren Ebenen:

| Ebene | Tests |
| --- | --- |
| Entscheidung des Resolvers | `test/resolver_decision_test.dart`, `test/german_title_test.dart`, `test/ygo_german_names_test.dart` |
| Bildvergleich | `test/art_decision_test.dart`, `test/art_match_test.dart` |
| Lesen und Kennungen | `test/signal_parser_test.dart`, `test/fine_print_test.dart`, `test/druckcode_nah_test.dart` |
| Kartentext | `test/kartentext_beleg_test.dart` |
| Ganzer Scan auf dem Gerät | `integration_test/fototest_test.dart`, `integration_test/licht_test.dart` |

Die Dateinamen stehen so im Repository. Ob eine Änderung eine Karte falsch übernimmt, zeigt am zuverlässigsten der Fototest mit echten Kartenfotos ([Tests](../entwicklung/tests.md)).
