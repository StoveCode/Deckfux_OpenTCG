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
