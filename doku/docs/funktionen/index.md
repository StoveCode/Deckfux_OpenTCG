# Funktionen

Dieser Abschnitt beschreibt, was die App außerhalb des Scans tut, und zwar aus Sicht des Codes: welche Klasse den Zustand hält, in welchen Tabellen er liegt und welche Regeln gelten. Wie die App bedient wird, steht in der `README.de.md` im Repository.

## Übersicht

| Funktion | Zu finden in der App | Ordner | Zustand hält | Seite |
| --- | --- | --- | --- | --- |
| Bibliothek | Reiter „Bibliothek“ | `lib/library`, `lib/scan/scan_session.dart` | `ScanSession` | [Bibliothek](bibliothek.md) |
| Decks | Reiter „Decks“ | `lib/trade` | `TradeStore` | [Decks](decks.md) |
| Handel | Reiter „Handel“ | `lib/trade` | `TradeStore` | [Handel](handel.md) |
| Preisalarme | Glocke im Reiter „Handel“ | `lib/alerts` | `PriceAlerts` | [Preisalarme](preisalarme.md) |
| Wertverlauf | Wert im Kopf der Bibliothek | `lib/library` | `ValueHistory` | [Wertverlauf](wert.md) |
| Sammlung teilen | Bibliothek, „Teilen“ | `lib/share` | `SharedStore` | [Sammlung teilen](teilen.md) |
| Cardmarket | Reiter „Cardmarket“ | `lib/cardmarket` | `CardmarketNavigator` | [Cardmarket-Reiter](cardmarket.md) |
| Lebenspunkte | Reiter „Decks“ und im Deck | `lib/play` | `LifeCounter` | [Lebenspunkte](lebenspunkte.md) |
| Einstellungen | Zahnrad | `lib/settings`, `lib/core/app_settings.dart` | `AppSettings` | [Einstellungen](einstellungen.md) |

Der Scan hat einen [eigenen Abschnitt](../scan/index.md).

## Was alle Funktionen gemeinsam haben

- **Ein Dienst je Bereich.** Jeder Bereich hat eine Klasse, die den Zustand hält, in die Datenbank schreibt und über `notifyListeners()` meldet, dass sich etwas geändert hat. Die Bildschirme hören darauf ([Zustand und Dienste](../architektur/zustand.md)).
- **Alles liegt auf dem Gerät.** Bibliothek, Decks, Handel, Alarme und Verlauf stehen in der SQLite-Datei der App ([Datenbank](../daten/datenbank.md)). Es gibt kein Konto und keinen Abgleich zwischen Geräten. Der Weg auf ein anderes Gerät ist die [Sicherungsdatei](../daten/sicherung.md).
- **Beide Spiele in einem Bestand.** Jede Zeile trägt ihr Spiel. Ist in den Einstellungen nur ein Spiel gewählt und das andere ausgeblendet, zeigen und zählen die Dienste dessen Zeilen nicht mit, gelöscht wird dabei nichts (`activeGames`, `hideOtherGames`).
- **Kopieren statt Schnittstelle.** Die App kauft und verkauft nicht selbst. Listen lassen sich als Text kopieren und bei Cardmarket einfügen, Produktseiten öffnet der [Cardmarket-Reiter](cardmarket.md).

## Wie die Bereiche zusammenhängen

```mermaid
flowchart LR
    Scan["Scan"] -->|"übernimmt Karten"| Lib["Bibliothek<br/>ScanSession"]
    Scan -->|"trägt in ein Deck ein"| Decks["Decks<br/>TradeStore"]
    Lib -->|"Besitz je Karte"| Decks
    Lib -->|"vormerken"| Handel["Handel<br/>TradeStore"]
    Handel -->|"Verkauf nimmt Exemplare heraus,<br/>Einkauf legt sie hinein"| Lib
    Preise["Cardmarket-Preise"] --> Lib
    Preise --> Decks
    Preise --> Alarme["Preisalarme"]
    Preise --> Wert["Wertverlauf"]
    Lib --> Wert
    Lib -->|"als Datei"| Teilen["Sammlung teilen"]
    Lib -->|"Produktseite öffnen"| CM["Cardmarket-Reiter"]
    Decks -->|"Wants kopieren,<br/>Produktseite öffnen"| CM
    Decks --> Leben["Lebenspunkte"]
```
