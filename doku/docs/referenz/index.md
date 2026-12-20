# Referenz

Nachschlageseiten. Drei davon entstehen bei jedem Bau der Dokumentation aus dem Quelltext und sind deshalb immer auf dem Stand des Codes ([Diese Dokumentation](../entwicklung/doku.md)).

| Seite | Inhalt | Herkunft |
| --- | --- | --- |
| [Code nach Ordnern](code/index.md) | Je Ordner unter `lib/` eine Seite: Dateien, Zeilenzahl, öffentliche Typen und Funktionen mit dem ersten Absatz ihres Doc-Kommentars, dazu die Importe zwischen den Ordnern. | erzeugt |
| [Datenbankschema](datenbankschema.md) | Jede Tabelle mit Spalten, Schlüsseln und Indizes, mit Hinweis, was später hinzukam. | erzeugt |
| [Pakete](pakete.md) | Die Abhängigkeiten aus `pubspec.yaml` und in welchen Ordnern sie genutzt werden. | erzeugt |
| [Glossar](glossar.md) | Begriffe, wie diese Dokumentation und die Kommentare im Code sie verwenden. | geschrieben |

## So führt ein Verweis zum Code

Die geschriebenen Seiten verweisen auf Dateien so:

> [`scan_session.dart`](code/scan.md#scan-session-dart)

Der Verweis führt auf den Abschnitt der Datei in der Code-Referenz. Dort stehen ihre öffentlichen Typen und Funktionen und ein Verweis „Quelltext“ auf die Datei im Repository.

Namen von Klassen und Methoden stehen im Text als Code, etwa `TradeStore.lines`. Über die Suche oben auf der Seite findet man die Datei dazu.

## Wo steht was im Repository

| Pfad | Inhalt |
| --- | --- |
| `lib/` | Der Code der App ([Aufbau des Codes](../architektur/aufbau.md)) |
| `test/` | Tests ohne Gerät, Beispieldaten unter `test/fixtures` |
| `integration_test/` | Tests auf Gerät, Emulator oder Simulator ([Tests](../entwicklung/tests.md#integrationstests)) |
| `tool/` | Skripte: Sprachprüfung, Prüfung des Release-Pakets, Bild-Hashes, Hilfen für den Emulator |
| `android/`, `ios/` | Plattformprojekte mit dem nativen Code der Kanäle ([Plattform](../architektur/plattform.md)) |
| `third_party/camera_avfoundation` | Geänderte Fassung des Kamera-Plugins für iOS |
| `assets/`, `assets_src/` | Symbol und Schrift, und woraus sie entstehen |
| `docs/` | Bilder der README |
| `doku/` | Diese Dokumentation |
| `README.md`, `README.de.md` | Bedienung und Überblick, englisch und deutsch |
| `RELEASING.md`, `PRIVACY.md`, `THIRD_PARTY.md`, `TRADEMARKS.md`, `CONTRIBUTING.md`, `LICENSE`, `NOTICE` | Release, Datenschutz, Bedingungen der Quellen, Marken, Beiträge, Lizenz |
