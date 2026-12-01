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

## Wann der Scan ohne Rückfrage übernimmt

Eine Karte gilt als sicher erkannt, wenn zwei unabhängige Belege zu genau
einer Version führen:

- Magic: Set und Nummer plus der Name (englisch, oder deutsch aus den
  Sprachdaten), oder Name, Nummer und Gesamtzahl. Bei doppelseitigen und
  Abenteuer-Karten genügt der Name der gelesenen Seite.
- Yu-Gi-Oh: Kartencode plus Druckcode, oder Druckcode plus Name, und das Set
  führt genau ein Cardmarket-Produkt. Ohne gelesenen Druckcode nie.
- Führt nur eine Kennung zu genau einer Version, zählt ein deutlich passendes
  Motiv im Kamerabild als zweiter Beleg (`lib/scan/art_decision.dart`): bei
  Yu-Gi-Oh der Druckcode allein, bei Magic Set und Nummer einer deutschen
  Karte ohne deutsche Sprachdaten, oder der Name einer Karte, die überhaupt
  nur einen Druck hat.
- Bei Magic wird ein sicheres Ergebnis mit dem Bild gegengeprüft: Zeigt das
  Bild ein anderes Motiv, fragt die App nach.

Immer eine Auswahl bleiben:

- Fassungen mit derselben gedruckten Nummer: Prerelease- und Promo-Pack-Karten
  (nur ein Stempel im Bild unterscheidet sie), The List, Mystery Booster.
- Nachdrucke mit gleichem Motiv, wenn die Nummer nicht lesbar ist. Das
  gelesene Copyright-Jahr engt die Auswahl ein, macht aber keinen Druck sicher.
- Mehrere Seltenheiten im selben Yu-Gi-Oh-Set. Welches Cardmarket-Produkt
  welche Seltenheit ist, steht in keiner Quelle, die Zuordnung ist nach Preis
  geschätzt.
- Karten in anderen Sprachen als Deutsch und Englisch, wenn der Titel nicht
  gegenzuprüfen ist.

## Daten in der App

`assets/daten/ygo_de_yugipedia.json` enthält die deutschen Yu-Gi-Oh-Namen, die
bei YGOPRODeck fehlen (Quelle Yugipedia, CC BY-SA, nur Seiten mit Medium TCG).
Neu erzeugen (rund 300 Abfragen bei Yugipedia, etwa sechs Minuten):

    python3 -I tool/ygo_de_sammeln.py roh.json
    python3 -I tool/ygo_de_liste.py roh.json assets/daten/ygo_de_yugipedia.json

Die App selbst fragt Yugipedia nur noch nach Karten, die neuer sind als die
Liste, und nur über den Kartencode. Spielmarken und Karten, bei denen
YGOPRODeck eine andere Nummer führt als Yugipedia, kommen allein über die
Liste zu ihrem deutschen Namen. Karten, die beim Stand der Liste noch keinen
deutschen Namen hatten, gelten als gefragt: Ihr Name kommt später mit den
Daten von YGOPRODeck oder beim Scannen der Karte.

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
