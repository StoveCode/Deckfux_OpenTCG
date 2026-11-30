# TCG Collector

Flutter-App für Android und iOS: Magic- und Yu-Gi-Oh-Karten mit der Kamera
erkennen und mit dem Cardmarket-Preis abgleichen. Ohne eigenen Server, ohne
kostenpflichtige Dienste.

Stand: Schritt 1B (Machbarkeit auf dem Gerät).

## Aufbau

- `lib/scan/` Kamera mit Kartenrahmen, Texterkennung (ML Kit), Auswertung der
  Zeilen, Abstimmung über mehrere Bilder
- `lib/data/` Zuordnung zur Karte (Scryfall, YGOPRODeck), Cardmarket-Dateien
  in SQLite, Messung des Magic-Imports
- `lib/cardmarket/` eingebettete Cardmarket-Seite

## Prüfen

    flutter analyze
    flutter test

Fototest mit ML Kit auf Gerät oder Emulator (Fotos liegen in den
Projektdateien, lokal unter `fototest/fotos/`):

    python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
    adb reverse tcp:8765 tcp:8765
    flutter test integration_test/fototest_test.dart -d <gerät>

## Bauen

    flutter build apk --release --target-platform android-arm64

Die Release-Datei ist vorerst mit dem Debug-Schlüssel dieses Rechners signiert.

## Web-Fassung (Schritt 5, Zweig `web`)

Derselbe Code läuft im Browser, ohne Kamera-Scan: ML Kit gibt es dort nicht,
Karten kommen über die Suche nach dem Namen. Bibliothek, Decks und Verkauf
liegen im Speicher des Browsers (IndexedDB) und sind von den Daten auf dem
Handy getrennt; die Sicherungsdatei überträgt sie.

    flutter build web --release
    docker compose -f docker/docker-compose.yml up -d --build

Danach läuft die App unter http://localhost:8080. Der Container liefert nur
Dateien aus und reicht die Cardmarket-Dateien unter `/cardmarket/` durch, weil
Cardmarket Abrufe aus dem Browser nicht erlaubt. `web/sqlite3.wasm` stammt aus
dem Release `sqlite3-3.5.2` von sqlite3.dart und muss zur Paketversion passen.

Bekannte Grenze: Die Web-Fassung immer nur in einem Browser-Tab öffnen. Zwei Tabs
schreiben unabhängig in denselben Browser-Speicher und können die Daten
beschädigen. Vorher eine Sicherung exportieren.
