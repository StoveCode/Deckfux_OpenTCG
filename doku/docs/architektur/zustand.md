# Zustand und Dienste

## Das Muster

Deckfux verwendet kein Paket für Zustandsverwaltung. Der Zustand liegt in Dienst-Klassen, die `ChangeNotifier` erweitern. Ein Dienst liest und schreibt die Datenbank, hält das Nötige im Speicher und ruft nach jeder Änderung `notifyListeners()`. Bildschirme hören mit `ListenableBuilder` oder `addListener` darauf.

```mermaid
flowchart LR
    Nutzer(["Nutzer tippt"]) --> Bildschirm
    Bildschirm -- "ruft Methode" --> Dienst["Dienst<br/>(ChangeNotifier)"]
    Dienst -- "SQL" --> DB[("SQLite")]
    Dienst -- "notifyListeners()" --> Bildschirm
    Dienst -- "notifyListeners()" --> Andere["andere Bildschirme<br/>und Dienste"]
```

Die Dienste entstehen genau einmal, als Felder von `_HomeShellState` in [`main.dart`](../referenz/code/lib.md#main-dart), und werden den Bildschirmen im Konstruktor mitgegeben. Es gibt keinen Service-Locator und keine globalen Dienst-Instanzen. Das macht die Abhängigkeiten eines Bildschirms an seinem Konstruktor ablesbar, und Tests können eigene Instanzen mit einer Datenbank an einem Testpfad einsetzen (`AppDb.at`).

## Die Dienste

| Dienst | Datei | Aufgabe |
| --- | --- | --- |
| `AppSettings` | [`core/app_settings.dart`](../referenz/code/core.md#app-settings-dart) | Alle Einstellungen, gespeichert in der Tabelle `meta`. Entsteht eine Ebene höher in `TcgCollectorApp`. |
| `CardLookup` | [`data/card_lookup.dart`](../referenz/code/data.md#card-lookup-dart) | Zugang zu allen Kartendaten. Besitzt `ApiClient`, `CardmarketData` (Preise), `CardData` (Datenpakete), `MagicResolver`, `YgoResolver`, `Legality` (Bannlisten) und `ArtHashIndex` (Bild-Hashes). |
| `ScanSession` | [`scan/scan_session.dart`](../referenz/code/scan.md#scan-session-dart) | Der Bestand der Bibliothek: Einträge, Ordner, Stückzahlen, Werte. |
| `TradeStore` | [`trade/trade_store.dart`](../referenz/code/trade.md#trade-store-dart) | Decks, Deckzeilen, Verkäufe und Einkäufe. Kennt `ScanSession`, um Decks mit dem Bestand abzugleichen. |
| `PriceAlerts` | [`alerts/price_alerts.dart`](../referenz/code/alerts.md#price-alerts-dart) | Preisalarme und ihre Prüfung. |
| `AlertDevice` | [`alerts/alert_service.dart`](../referenz/code/alerts.md#alert-service-dart) | Mitteilungen und Hintergrundlauf des Geräts. Tests geben eine eigene Fassung mit. |
| `ValueHistory` | [`library/value_history.dart`](../referenz/code/library.md#value-history-dart) | Wertverlauf der Sammlung und Preisverlauf je Karte. |
| `SharedStore` | [`share/shared_store.dart`](../referenz/code/share.md#shared-store-dart) | Geteilte Sammlungen anderer. |
| `CardImageDownload` | [`data/image_download.dart`](../referenz/code/data.md#image-download-dart) | Kartenbilder vorab laden. |
| `UpdateCheck` | [`core/update_check.dart`](../referenz/code/core.md#update-check-dart) | Sieht nach einer neuen Version. |
| `CardmarketNavigator` | [`cardmarket/cardmarket_tab.dart`](../referenz/code/cardmarket.md#cardmarket-tab-dart) | Steuert die eingebettete Webseite von außen (Produktseite öffnen, zurück). |
| `TextRecognitionService` | [`scan/text_recognition_service.dart`](../referenz/code/scan.md#text-recognition-service-dart) | Die Texterkennung. Kein `ChangeNotifier`, aber ebenfalls einmal gebaut und geteilt. |

Die Abhängigkeiten zwischen den Diensten stehen in ihren Konstruktoren:

```mermaid
flowchart TB
    DB[("AppDb")]
    CL["CardLookup"]
    CM["CardmarketData<br/>(Preise)"]
    SS["ScanSession<br/>(Bibliothek)"]
    TS["TradeStore<br/>(Decks, Handel)"]
    VH["ValueHistory"]
    PA["PriceAlerts"]
    SH["SharedStore"]
    CL --> DB
    CL --> CM
    SS --> DB
    SS --> CM
    TS --> DB
    TS --> CM
    TS --> SS
    VH --> DB
    VH --> CM
    PA --> DB
    SH --> DB
```

## Globale Werte

Wenige Werte sind bewusst global, weil fast jede Datei sie braucht und ein Durchreichen durch alle Konstruktoren nichts gewinnen würde:

| Wert | Datei | Bedeutung |
| --- | --- | --- |
| `appLanguage` | [`core/language.dart`](../referenz/code/core.md#language-dart) | Sprache der Oberfläche. Die Funktion `tr('Deutsch', 'English')` liest sie ([Texte und Sprache](../entwicklung/sprache.md)). |
| `activeGames`, `hideOtherGames` | [`scan/frame_reading.dart`](../referenz/code/scan.md#frame-reading-dart) | Die gewählten Spiele und ob das andere ausgeblendet wird. |
| `priceBasis` | [`data/models.dart`](../referenz/code/data.md#models-dart) | Welcher Cardmarket-Preis als „der Preis“ gilt. |
| `HostPause.shared` | [`core/host_pause.dart`](../referenz/code/core.md#host-pause-dart) | Vom Server erbetene Pausen, für alle Abrufe gemeinsam ([Netz](../daten/netz.md)). |

`AppSettings` setzt diese Werte beim Start und bei jeder Änderung. Isolates beginnen mit den Vorgabewerten. Deshalb übergibt `runInIsolate` die Sprache ausdrücklich an den neuen Isolate, sonst kämen dessen Fehlermeldungen immer auf Deutsch ([`app_db.dart`](../referenz/code/data.md#app-db-dart)).

## Navigation

Die App verwendet den einfachen `Navigator` von Flutter mit `MaterialPageRoute` und Blättern (`showModalBottomSheet`). Es gibt keine benannten Routen und kein Router-Paket. Zwischen den Reitern springt man über Rückrufe, die `HomeShell` den Bildschirmen mitgibt, zum Beispiel `onShowDeck` vom Scan in ein Deck. Das Ziel wandert dabei über einen `ValueNotifier` (`_deckToOpen`, `_folderToOpen`) in den anderen Reiter.

Zwei `NavigatorObserver` hängen an der App: Einer nimmt eine Meldung am unteren Rand weg, sobald eine Seite auf- oder zugeht, der andere schließt die Tastatur bei der Rückkehr auf eine Seite ([`text_fields.dart`](../referenz/code/core.md#text-fields-dart)).
