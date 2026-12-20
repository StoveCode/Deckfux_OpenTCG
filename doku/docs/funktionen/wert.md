# Wertverlauf

Die Preisdatei von Cardmarket kennt nur den Stand von heute. Damit die App trotzdem zeigen kann, wie sich der Wert der Sammlung entwickelt, schreibt sie an jedem Tag, an dem sie läuft, selbst mit. Zuständig ist `ValueHistory` in [`value_history.dart`](../referenz/code/library.md#value-history-dart).

## Was mitgeschrieben wird

| Tabelle | Inhalt | Für |
| --- | --- | --- |
| [`value_history`](../referenz/datenbankschema.md#value_history) | Wert der Sammlung je Tag und Spiel | die Linie der Seite „Wert“ |
| [`price_history`](../referenz/datenbankschema.md#price_history) | je Produkt und Tag Trend und niedrigster Preis, beide auch für Foil | Preisverlauf je Karte, Gewinner und Verlierer |

`record` schreibt den Stand von heute: den Wert je Spiel und den Preis jeder eigenen Karte und jeder Karte mit [Preisalarm](preisalarme.md). Mehrere Aufrufe am selben Tag überschreiben einander, der letzte gilt. `main.dart` ruft `record` nicht bei jeder Änderung sofort, sondern gebündelt mit zwei Sekunden Abstand (`_noteValue`).

Regeln:

- Der Wert steht je Spiel da, auch für ein ausgeblendetes. So stimmt der Verlauf wieder, wenn man es später einblendet. Gezeigt wird nur, was sichtbar ist.
- Die Preise der eigenen Karten bleiben 40 Tage lang für jeden Tag stehen (`dailyFor`). Ältere Tage dünnt `record` aus: Es bleibt der erste Tag jedes Monats, an dem die App lief.
- Bis 1.33.1 schrieb die App nur den Trend mit. Mit der Preisart „Niedrigster Preis“ zählen solche Zeilen nicht (`_counts`), sonst spränge die Linie an dem Tag, an dem der niedrigste Preis dazukam.

## Die Seite „Wert“

[`ValueScreen`](../referenz/code/library.md#value-screen-dart) öffnet sich über den Wert oben in der Bibliothek.

| Bereich | Quelle | Regel |
| --- | --- | --- |
| Linie | `holdingsSeries`, gezeichnet von [`ValueChart`](../referenz/code/library.md#value-chart-dart) | Der Wert der Karten, wie sie heute in der Bibliothek liegen, zu den Preisen jedes Tages. |
| Zeitraum | `ValueRange` | Woche (7 Tage), Monat (30), Jahr (365) oder alles. |
| Gestiegen und gefallen | `movers` | Karten, deren Preis heute anders ist als zu Beginn des Zeitraums, die größte Änderung in Euro zuerst. |
| Seit dem Kauf | `holdings` | Karten mit Kaufpreis: was sie gekostet haben und was sie heute wert sind. |

Die wichtigste Regel steckt in `holdingsSeries`: Die Linie rechnet mit dem **heutigen Bestand**. Karten, die man hinzufügt oder entfernt, ändern den Verlauf also nicht, nur Preise tun es. Kennt der Verlauf für eine Karte an einem Tag noch keinen Preis, gilt ihr erster bekannter, ganz ohne Verlauf der von heute.

Ein Finger auf der Fläche wählt einen Tag (`onScrub`), die Seite zeigt dann Datum und Wert dieses Tages. Die Listen zeigen höchstens fünf Zeilen, die letzte führt zu allen.

## Preisverlauf einer Karte

[`price_history.dart`](../referenz/code/library.md#price-history-dart) zeigt zu einer Karte den Preis von heute und wie er sich bewegt hat, seit die App ihn mitschreibt (`priceSeries`). Mitgeschrieben wird nur für eigene Karten und für Karten mit Preisalarm (`tracked`).

## Sicherung

Der Wertverlauf steht in der [Sicherungsdatei](../daten/sicherung.md), die Preise je Karte und Tag seit 1.35.0 ebenfalls (`BackupExtras`). Er wird nur übernommen, wenn die Sicherung die Bibliothek ersetzt. Kommt ihr Inhalt nur dazu, bleibt der Verlauf des Geräts, weil sich zwei Verläufe nicht sinnvoll mischen lassen.

## Tests

`test/value_history_test.dart`, `test/value_screen_test.dart`.
