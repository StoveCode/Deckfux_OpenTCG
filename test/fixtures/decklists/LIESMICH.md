# Echte Decklisten für die Tests des Deck-Imports

Abgerufen am 2026-12-08 für `test/deck_import_real_lists_test.dart`.

| Datei | Quelle | Format |
|---|---|---|
| `mtgtop8-modern-affinity.txt` | MTGTop8, MTGO Challenge 32 (Modern, 2026-12-06), Affinity (solaec0501), Deck 920993, Export „MTGO“ | MTGO-Text, Sideboard mit Überschrift |
| `mtgtop8-modern-affinity.dec` | dasselbe Deck, Export „.dec“ | Magic Workstation: `// NAME :`, `[SET]`, `SB:` |
| `mtgtop8-modern-esper-blink.txt` | MTGTop8, MTGO Challenge 32 (Modern, 2026-12-06), Esper Blink (St1ffler), Deck 921004, Export „MTGO“ | MTGO-Text |
| `mtgtop8-cedh-thrasios-tymna.txt` | MTGTop8, CCS cEDH Invitational Qualifier #6, Thrasios + Tymna (Canon Taylor), Deck 921061, Export „MTGO“ | MTGO-Text, die beiden Commander als Sideboard |
| `mtgtop8-cedh-thrasios-tymna.dec` | dasselbe Deck, Export „.dec“ | Magic Workstation, Commander als `SB:` |
| `ygoprodeck-fiendsmith-toon.ydk` / `.ydke.txt` | YGOPRODeck, Deck 748432 „Fiendsmith Toon“ (Tournament Meta Decks) | YDK und `ydke://` |
| `ygoprodeck-ars-magna-artmage.ydk` / `.ydke.txt` | YGOPRODeck, Deck 748418 „Ars Magna Power Patron Artmage“ | YDK und `ydke://` |
| `scryfall-karten.json` | Scryfall `/cards/collection`, alle Karten der Magic-Listen, auf die Felder gekürzt, die die App einliest | JSON |
| `ygoprodeck-karten.json` | YGOPRODeck `cardinfo.php`, alle Passcodes der Yu-Gi-Oh-Listen (Name, Art) | JSON |

Hinweise:

- Die MTGTop8-Dateien sind der Text der Exporte, wie die Seite ihn ausgibt.
- YGOPRODeck bietet YDK und ydke nur über Knöpfe an. Die beiden Dateien je
  Deck sind darum aus den Passcodes und Anzahlen der Deckseite gebaut, in der
  Reihenfolge der Seite: YDK mit `#main`, `#extra`, `!side`, ydke nach der
  Referenz `ydke.js` von Project Ignis (Base64, je Karte vier Byte Little
  Endian, Bereiche durch `!` getrennt). Die Kopfzeile `#created by` ist
  nicht die von YGOPRODeck.
- Nicht verwendet, weil die Bedingungen automatisches Abrufen oder Kopieren
  untersagen: EDHREC und Archidekt (Nutzungsbedingungen Abschnitt 2 und 3),
  MTGGoldfish (robots.txt sperrt ClaudeBot, Claude-Web und anthropic-ai ganz
  und `/deck/download*` für alle). Moxfield: Nutzungsbedingungen waren nicht
  abrufbar, darum ebenfalls nicht verwendet.
- Deutsche Decklisten liefert keine der genutzten Quellen.
