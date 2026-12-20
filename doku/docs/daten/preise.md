# Preise

Alle Preise stammen aus der öffentlichen Preisdatei von Cardmarket, die einmal täglich neu erscheint. Die App berechnet keine eigenen Preise.

## Vom Download zur Tabelle

[`cardmarket_data.dart`](../referenz/code/data.md#cardmarket-data-dart) lädt je Spiel die Datei `price_guide_<n>.json` und liest sie in die Tabelle `prices` ein. Der Schlüssel ist die Cardmarket-Produktnummer (`id_product`).

| Spalte in `prices` | Bedeutung |
| --- | --- |
| `trend`, `trend_foil` | Trendpreis, normal und Foil |
| `low`, `low_foil` | niedrigster Preis, normal und Foil |
| `avg`, `avg1`, `avg7`, `avg30` | Durchschnitte über verschiedene Zeiträume |
| `avg_foil` | Durchschnitt Foil |

Geprüft wird höchstens alle drei Stunden (`checkEvery`), und geladen wird nur eine geänderte Datei ([Datenquellen](quellen.md#nur-laden-was-sich-geandert-hat)). Scheitert eine Prüfung, stellt die App den Zeitstempel so, dass sie es nach zehn Minuten erneut versucht statt erst nach drei Stunden.

Kennt die Preisdatei ein Magic-Produkt nicht, kann ein Preis ersatzweise von Scryfall kommen. `PriceInfo.source` nennt dann „Scryfall“ statt „Cardmarket“.

## Welcher Preis gilt

Der Nutzer wählt in den Einstellungen die Preisart: Trend oder niedrigster Preis. Die Wahl liegt im globalen Wert `priceBasis` in [`models.dart`](../referenz/code/data.md#models-dart). Alles, was einen Preis zeigt oder summiert, liest ihn über `PriceInfo.value` und rechnet so mit der gewählten Art.

```mermaid
flowchart TB
    S{"Preisart"} -- "Trend" --> T{"Trend normal > 0?"}
    T -- "ja" --> T1["Trend normal"]
    T -- "nein" --> T2["Foil-Trend<br/>(Druck gibt es nur als Foil)"]
    S -- "niedrigster" --> L{"nur als Foil?"}
    L -- "nein" --> L1{"niedrigster normal > 0?"}
    L1 -- "ja" --> L2["niedrigster normal"]
    L1 -- "nein" --> L3["Trend normal<br/>(Ersatz)"]
    L -- "ja" --> L4["niedrigster Foil,<br/>sonst Foil-Trend"]
```

Die Regeln dahinter stehen als Kommentare an `PriceInfo`:

- **Null und 0 heißen „kein Preis“.** Die Preisdatei schreibt beides, die App behandelt beides als fehlend.
- **Nur-Foil-Drucke.** Drucke, die es nur als Foil gibt (viele Secret-Lair-Karten, Promos, Karten aus Sammler-Boostern), führt Cardmarket mit Trend 0 und dem Preis allein im Foil-Feld. Dann gilt der Foil-Preis (`foilOnly`).
- **Keine Karte verliert durch die Wahl ihren Preis.** Kennt Cardmarket keinen niedrigsten Preis, gilt auch bei der Preisart „niedrigster“ der Trend.
- **Der andere Preis steht daneben.** `besideText` liefert die jeweils andere Preisart als Nebenangabe, zum Beispiel „ab 1,00 €“ neben dem Trend.

Für ein Foil-Exemplar gilt der Foil-Preis und ersatzweise der normale, für alle anderen `value` (`SessionEntry.unitValue` in [`scan_session.dart`](../referenz/code/scan.md#scan-session-dart)). Als Foil gilt ein Exemplar, wenn der Nutzer es so gekennzeichnet hat oder es den Druck nur als Foil gibt.

## Wert eines Eintrags

Der Wert eines Eintrags der Bibliothek ist Stückzahl mal Preis seiner Version. Zwei Sonderfälle:

- **Proxys zählen nicht.** Ein Exemplar, das als Proxy markiert ist (`library.proxy`), trägt nichts zum Wert der Sammlung bei (`worth`).
- **Yu-Gi-Oh mit mehreren Produkten im Druck.** Ohne gewählte Seltenheit gilt das günstigste Produkt des Drucks. Hat der Nutzer eine Seltenheit gewählt und kennt die App das passende Produkt (`cm_versions`), gilt dessen Preis ([Kartendaten](kartendaten.md#zuordnung-zu-cardmarket)).

Nach jedem Laden neuer Preise ruft `HomeShell` `ScanSession.reload()` auf, damit die Bibliothek ihre Werte neu rechnet.

## Verlauf

[`value_history.dart`](../referenz/code/library.md#value-history-dart) schreibt zwei Verläufe:

| Tabelle | Inhalt | Schlüssel |
| --- | --- | --- |
| `value_history` | Wert und Kartenzahl der Sammlung je Tag und Spiel | `(day, game)` |
| `price_history` | Trend und niedrigster Preis je Tag für jede Karte, die in der Bibliothek liegt oder einen Alarm hat | `(id_product, day)` |

Der Verlauf entsteht auf dem Gerät, ab dem Tag, an dem die App den Preis einer Karte zum ersten Mal mitschreibt. Die Preisdatei selbst enthält nur den aktuellen Stand. Für die letzten 40 Tage (`dailyFor`) bleibt jeder Tag erhalten, davor nur der erste Tag jedes Monats. Seit Version 1.34.0 schreibt der Verlauf beide Preisarten mit, damit die Linie beim Wechsel der Preisart nicht springt.

Mehr dazu, wie der Verlauf angezeigt wird, steht unter [Wert und Verlauf](../funktionen/wert.md).

## Anzeige

`formatEuro` formatiert Beträge je nach Sprache der Oberfläche: „12,50 €“ auf Deutsch, „€12.50“ auf Englisch. Fehlt ein Preis, steht dort „kein Preis“ und nicht 0.
