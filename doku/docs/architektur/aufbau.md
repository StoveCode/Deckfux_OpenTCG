# Aufbau und Abhängigkeiten

## Ordner im Repository

| Pfad | Inhalt |
| --- | --- |
| `lib/` | Der gesamte Dart-Code der App. |
| `test/` | Unit- und Widget-Tests, eine Datei je Thema. |
| `integration_test/` | Tests, die die echte App auf Emulator, Simulator oder Gerät bedienen, dazu `support/` mit der nachgestellten Kamera. |
| `test_driver/` | Treiber für die Integrationstests. |
| `tool/` | Hilfsprogramme: Prüfung der Texte, Prüfung einer fertig gebauten App, Erzeugen der Bild-Hashes, Kamerabilder für den Emulator. |
| `android/`, `ios/` | Die nativen Hüllen mit eigenem Kotlin- und Swift-Code. |
| `third_party/camera_avfoundation/` | Angepasste Kopie des iOS-Kamera-Plugins, in `pubspec.yaml` als Überschreibung eingetragen. |
| `assets/`, `assets_src/` | Schriften, Symbole und ihre Vorlagen. |
| `docs/` | Bilder für die README-Dateien. |
| `doku/` | Diese Dokumentation. |

## Ordner unter `lib/`

Die Ordner folgen den Funktionen der App. Aktuelle Zahlen und alle Dateien stehen unter [Code nach Ordnern](../referenz/code/index.md).

| Ordner | Aufgabe |
| --- | --- |
| [`main.dart`](../referenz/code/lib.md) | Einstieg, App-Rahmen, die fünf Reiter, das stündliche Auffrischen. |
| [`core/`](../referenz/code/core.md) | Was alle brauchen: Einstellungen, Aussehen, Sprache, Bildspeicher, Abruflimits, Sicherung, Update-Prüfung, Textnormalisierung. |
| [`data/`](../referenz/code/data.md) | Datenbank, HTTP-Client, das Laden und Einlesen aller Quellen, Preise, die Zuordnung einer gelesenen Karte (Resolver), die Suche. |
| [`scan/`](../referenz/code/scan.md) | Kamera, Texterkennung, Abstimmung über mehrere Bilder, Bildvergleich, Mehrfach-Scan. Hier liegt auch `ScanSession`, der Bestand der Bibliothek. |
| [`library/`](../referenz/code/library.md) | Bildschirme der Bibliothek: Liste, Album, Kartenblatt, Filter, Ordner, Wert, Import und Export. |
| [`trade/`](../referenz/code/trade.md) | Decks mit Formaten und Regeln, Verkauf und Einkauf, Verkaufsvorschlag. |
| [`alerts/`](../referenz/code/alerts.md) | Preisalarme samt Prüfung im Hintergrund und Mitteilungen. |
| [`share/`](../referenz/code/share.md) | Sammlung als Datei teilen und geteilte Sammlungen anderer ansehen. |
| [`cardmarket/`](../referenz/code/cardmarket.md) | Die eingebettete Cardmarket-Webseite. |
| [`play/`](../referenz/code/play.md) | Zähler für Lebenspunkte. |
| [`settings/`](../referenz/code/settings.md) | Einstellungen, erster Start, Kartenbilder vorab laden, Seite „Datenverkehr“. |

## Wer nutzt wen

Das Bild zeigt die Richtung der Importe zwischen den Ordnern. Die genauen Zahlen stehen in der [Import-Tabelle](../referenz/code/index.md#importe-zwischen-den-ordnern), die bei jedem Bau neu gezählt wird.

```mermaid
flowchart TB
    main["main.dart"]
    subgraph Funktionen
        library
        trade
        alerts
        share
        settings
        play
        cardmarket
    end
    scan
    data
    core
    main --> Funktionen
    main --> scan
    Funktionen --> scan
    Funktionen --> data
    Funktionen --> core
    scan --> data
    scan --> core
    data --> core
    data -. "Typen wie Game" .-> scan
    core -. "Sicherung, Zurücksetzen" .-> data
    core -.-> scan
```

Durchgezogene Pfeile sind die Hauptrichtung, gestrichelte die Rückwege. Drei Punkte sind wichtig, um den Code richtig zu lesen:

1. **Es gibt keine strenge Schichtung.** `data` importiert aus `scan`, und `core` importiert aus `data`, `scan`, `library`, `trade` und `alerts`. Das ist gewachsen und kein Versehen der Zählung.
2. **`data` braucht `scan` wegen gemeinsamer Typen.** Das Enum `Game` und die Typen eines gelesenen Bildes stehen in [`frame_reading.dart`](../referenz/code/scan.md#frame-reading-dart), das Ergebnis der Abstimmung in [`scan_aggregator.dart`](../referenz/code/scan.md#scan-aggregator-dart). Die Resolver in `data` nehmen diese Typen entgegen.
3. **`core` kennt die Dienste wegen Sicherung und Zurücksetzen.** [`app_backup.dart`](../referenz/code/core.md#app-backup-dart) und [`app_reset.dart`](../referenz/code/core.md#app-reset-dart) müssen jeden Bestand ansprechen und importieren deshalb die Dienste aus den Funktionsordnern.

!!! note "Der Bestand der Bibliothek liegt in `scan/`"
    Die Klasse `ScanSession` in [`scan_session.dart`](../referenz/code/scan.md#scan-session-dart) ist der Speicher der Bibliothek und nicht nur der des laufenden Scans. Der Name stammt aus der Zeit, als die App nur scannen konnte. Wer die Bibliothek ändern will, findet die Logik dort und die Bildschirme in `library/`.

## Oberfläche und Logik in einem Ordner

Innerhalb eines Ordners liegen Bildschirme und Logik nebeneinander. Als Faustregel für die Dateinamen:

| Muster | Bedeutung | Beispiele |
| --- | --- | --- |
| `*_screen.dart` | Ein ganzer Bildschirm. | `scan_screen.dart`, `library_screen.dart`, `decks_screen.dart` |
| `*_sheet.dart`, `*_sheets.dart`, `*_picker.dart`, `*_dialogs.dart` | Ein Blatt, das von unten aufgeht, eine Auswahl oder eine Rückfrage. | `card_sheet.dart`, `rarity_picker.dart`, `copy_dialogs.dart` |
| `*_store.dart`, `*_session.dart`, `*_data.dart` | Ein Dienst mit Zustand und Zugriff auf die Datenbank. | `trade_store.dart`, `scan_session.dart`, `card_data.dart` |
| übrige Namen nach ihrer Aufgabe | Logik ohne Oberfläche, einzeln testbar. | `ygo_resolver.dart`, `art_matcher.dart`, `signal_parser.dart`, `deck_formats.dart` |

Zu 45 der 130 Dateien gibt es eine gleichnamige Testdatei unter `test/` (Stand 1.35.0), etwa `signal_parser_test.dart` zu `signal_parser.dart`. Die übrigen Tests sind nach ihrem Thema benannt (siehe [Tests](../entwicklung/tests.md)).
