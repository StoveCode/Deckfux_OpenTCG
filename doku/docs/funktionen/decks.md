# Decks

Decks sind Listen von Karten mit Stückzahl, abgeglichen mit der Bibliothek. Den Zustand hält `TradeStore` in [`trade_store.dart`](../referenz/code/trade.md#trade-store-dart), derselbe Dienst wie für den [Handel](handel.md). Die Oberfläche beginnt in [`decks_screen.dart`](../referenz/code/trade.md#decks-screen-dart).

## Datenmodell

| Tabelle | Inhalt |
| --- | --- |
| [`decks`](../referenz/datenbankschema.md#decks) | Spiel, Name, Format, bei EDH das Bracket, Ordner. |
| [`deck_entries`](../referenz/datenbankschema.md#deck_entries) | Zeilen eines Decks: Name, Stückzahl, Version, Bereich, Proxy, Commander. |
| [`deck_folders`](../referenz/datenbankschema.md#deck_folders) | Ordner für Decks. Ein Deck liegt in höchstens einem. |

Die Tabelle `deck_cards` stammt aus Fassungen vor 0.7.0, die nur Namen kannten. `AppDb` überträgt ihre Zeilen beim Öffnen einmal nach `deck_entries`, als Karten ohne festgelegte Version, und leert sie.

### Zeilen und Versionen

Eine Karte kann in einem Deck mehrfach stehen: einmal ohne festgelegte Version („jede Version ist recht“) und einmal je festgelegter Version. Der Schlüssel dafür ist `version_key` (`TradeStore.versionKey`): leer für eine beliebige Version, sonst das Cardmarket-Produkt oder Set und Nummer. Die Seltenheit gehört nicht zum Schlüssel, weil sich ihr Text mit neuen Kartendaten ändern kann.

Der eindeutige Index `(deck_id, name, version_key, zone)` sorgt dafür, dass dieselbe Version im selben Bereich nur einmal steht. `addCard`, `setLineVersion` und `setLineZone` führen Zeilen zusammen, statt eine zweite anzulegen.

Karten stehen unter ihrem englischen Namen. `_canonical` übersetzt einen deutschen Namen aus einer eingefügten Liste, wenn die Daten ihn kennen.

### Bereiche

`DeckZone` kennt `main`, `side` und `extra`.

- **Magic:** Hauptdeck und Sideboard.
- **Yu-Gi-Oh:** Main, Extra und Side Deck. Ob eine Karte ins Extra Deck gehört, entscheidet ihre Art (Fusions-, Synchro-, Xyz- und Link-Monster). Gespeichert wird nur, ob sie im Side Deck liegt (`_zoneOf`, `_stored`). Ist die Art unbekannt, steht die Karte im Main Deck und lässt sich von Hand verschieben (`zoneOpen`).

## Abgleich mit der Bibliothek

`TradeStore.lines(deck)` liefert die Zeilen eines Decks als `DeckLine`, jede mit Besitz und Preis. Der Abgleich läuft je Kartenname in drei Schritten:

```mermaid
flowchart TB
    A["Exemplare der Karte<br/>in der Bibliothek"] --> B["1. Zeilen mit festgelegter Version<br/>nehmen sich genau diese Version"]
    B --> C["2. Was ihnen fehlt, nehmen sie<br/>aus anderen Versionen der Karte"]
    C --> D["3. Die Zeile ohne festgelegte Version<br/>bekommt, was übrig bleibt"]
    D --> E["Rest: fehlt, also zu kaufen<br/>oder als Proxy gespielt"]
```

Dabei gilt:

- Jedes Exemplar der Bibliothek deckt höchstens eine Zeile des Decks. Jedes Deck rechnet für sich: `lines` liest nur die Zeilen dieses Decks und die ganze Bibliothek. Dasselbe Exemplar kann deshalb in zwei Decks als vorhanden zählen.
- Deckt ein anderer Druck oder ein anderes Motiv eine Zeile, zählt er mit (`ownedOtherUsed`), und die Zeile sagt es dazu.
- Proxys aus der Bibliothek decken eine Zeile wie echte Karten, echte Exemplare zählen zuerst (`ownedProxy`).
- `used` nennt die Einträge der Bibliothek, aus denen sich die Zeile bedient. Das Blatt der Deckzeile zeigt damit, woher die Karte kommt.

### Preis einer Zeile

`unitPrice` ist bei festgelegter Version ihr Trendpreis, sonst der günstigste Trendpreis über alle Versionen der Karte (`cheapest`). Die günstigsten Preise werden gemerkt, solange Preise und Kartendaten dieselben sind, weil die Übersicht der Decks sie für jede Zeile braucht. `missingCost` summiert, was die fehlenden Karten kosten, Proxys nicht.

### Als Proxy spielen

Der Schalter an einer Zeile greift in Deck und Bibliothek zugleich (`proxyOn`, `proxyOff`):

| Lage | Schalter an bewirkt |
| --- | --- |
| Der Zeile fehlt etwas | Das Fehlende wird als Proxy gespielt statt gekauft. |
| Alles ist da, die Bibliothek hat Proxys der Karte | Die Zeile nimmt sich diese Proxys. |
| Alles ist da, kein Proxy in der Bibliothek | Das echte Exemplar im Deck wird in der Bibliothek zum Proxy. Ist nicht eindeutig, welches, fragt die App (`ProxyChange.ask`). |

Füllen später echte Karten die Zeile, verliert sie die Markierung von selbst (`_clearStaleProxies`). Sonst fiele ein danach wieder fehlendes Exemplar still aus der Liste der zu kaufenden Karten.

## Formate und Regeln

Ein Deck kann ein Format tragen ([`deck_formats.dart`](../referenz/code/trade.md#deck-formats-dart), `DeckFormat.all`).

| Spiel | Formate |
| --- | --- |
| Magic | Standard, Pioneer, Modern, Legacy, Vintage, Pauper, EDH (Commander), Brawl, Limited |
| Yu-Gi-Oh | Advanced, Traditional, Speed Duel, GOAT, Edison |

`DeckRules.check` prüft ein Deck gegen sein Format und liefert eine Liste von `DeckIssue`. Die Prüfung blockiert nichts, sie sagt nur, was nicht passt:

- zu viele Exemplare einer Karte,
- falsche Größe von Deck, Sideboard oder Extra Deck,
- Karten, die im Format nicht erlaubt sind.

Ob eine Karte erlaubt ist, kommt aus den Bannlisten und Kartenpools, die `Legality` in [`legality.dart`](../referenz/code/data.md#legality-dart) auf dem Gerät hält und höchstens einmal am Tag erneuert ([Quellen und Aktualisierung](../daten/quellen.md)). Fehlen die Angaben zu einer Karte, meldet die Prüfung nichts (`allows` liefert dann `null`).

Die Zahlen je Format (Stückzahl je Karte, Mindest- und Höchstgröße) stehen als Konstanten in `DeckFormat` und werden hier nicht wiederholt, damit sie nicht auseinanderlaufen.

### EDH: Commander und Brackets

- **Commander wählen:** [`CommanderPickerScreen`](../referenz/code/trade.md#commander-picker-dart) sucht bei Scryfall nur unter Karten, die Commander sein können (`is:commander`), bis zu zwei (Partner, Hintergrund). `setCommanders` legt sie fest.
- **Brackets:** [`edh_brackets.dart`](../referenz/code/trade.md#edh-brackets-dart) bildet das Bracket-System von Wizards ab. `EdhReport.estimate` nennt die niedrigste Stufe, zu der die Karten passen, mit Gründen. Das ist eine Schätzung, cEDH (Stufe 5) ergibt sich nie aus den Karten.
- **Datenquellen:** Die Liste der Game Changer kommt von Scryfall (`is:gamechanger`), wird gemerkt und höchstens einmal am Tag erneuert (`GameChangers`). Massen-Landzerstörung, Extrazüge und Combos prüft Commander Spellbook (`EdhCheck`). Das Ergebnis wird je Deck gemerkt und erst neu geholt, wenn sich die Karten ändern. Das Sideboard zählt dabei nicht.

## Deck anlegen und füllen

| Weg | Stelle | Bemerkung |
| --- | --- | --- |
| Neues Deck | [`NewDeckScreen`](../referenz/code/trade.md#new-deck-screen-dart) | Spiel, Name, Format und optional eine eingefügte Deckliste. |
| Liste einfügen | [`deck_list.dart`](../referenz/code/trade.md#deck-list-dart) | Liest Listen, wie Arena, Moxfield, Archidekt, MTGO und YGOPRODeck sie schreiben. |
| Suche im Deck | [`deck_search_screen.dart`](../referenz/code/trade.md#deck-search-screen-dart) | `addCard`: Ohne Version ist jede Version recht. Steht die Karte in dieser Version schon im Deck, steigt die Stückzahl. |
| Aus der Bibliothek | `planFill` | Siehe unten. |
| Scan | [Scan-Ziel](../scan/uebernehmen.md) | Ein Deck kann Ziel des Scans sein, auch das Side Deck. |

`planFill` legt eine Auswahl der Bibliothek ins Deck. Die gewählten Karten zählen dort schon als vorhanden. Deshalb bekommt das Deck von jeder Karte nur so viele, wie ihm bis zur gewählten Zahl fehlen: Stehen von vier gewählten schon zwei auf der Liste, kommen zwei dazu. Dieselbe Auswahl zweimal verdoppelt nichts.

## Auswertungen

| Funktion | Stelle | Inhalt |
| --- | --- | --- |
| Statistik | [`deck_stats.dart`](../referenz/code/trade.md#deck-stats-dart) | Magic: Manakurve, Farben der Kosten, Kartentypen, gezählt wird das Hauptdeck samt Commander. Yu-Gi-Oh: Monster, Zauber und Fallen im Main Deck, Arten im Extra Deck. |
| Probehand | [`sample_hand.dart`](../referenz/code/trade.md#sample-hand-dart) | Sieben Karten bei Magic, fünf bei Yu-Gi-Oh. Der Mulligan folgt der Regel von Magic. Gemischt wird nur das Hauptdeck. |
| Lebenspunkte | [Lebenspunkte](lebenspunkte.md) | Aus dem Deck heraus mit dessen Spiel und Format. |

Was die Daten auf dem Gerät für die Statistik nicht hergeben, holt die Seite einmal nach (Manawerte von Scryfall, Kartenarten von YGOPRODeck).

## Kaufen: Text statt Schnittstelle

Die App bestellt nichts. Sie liefert Text für die Wants-Liste von Cardmarket und öffnet Produktseiten im [Cardmarket-Reiter](cardmarket.md).

- `deckText` schreibt die Deckliste, eine Karte je Zeile. Hat das Deck mehrere Bereiche, steht jeder für sich mit Überschrift.
- `missingBlocks` schreibt die fehlenden Karten in Blöcken zu höchstens 150 Zeilen, weil eine Wants-Liste bei Cardmarket so viele Einträge fasst. Bei mehr Zeilen wählt man den Block (`pickBlock` in [`copy_dialogs.dart`](../referenz/code/trade.md#copy-dialogs-dart)).
- Mit Set in Klammern oder nur mit Namen, wählbar beim Kopieren.
- Fehlende Karten lassen sich als Einkauf vormerken (`planPurchase`). Was schon im Einkauf steht, rechnet `incomingFor` den Zeilen an, damit das Deck dieselbe Karte nicht zweimal anbietet.

## Verbindung zur Bibliothek

- Das Kartenblatt der Bibliothek zeigt, in welchen Decks eine Karte steht und wie oft (`copiesInDecks`, `inDecksLine`).
- Das Deck öffnet für seine Exemplare dasselbe Kartenblatt wie die Bibliothek ([Bibliothek](bibliothek.md#kartenblatt)).
- Ändert sich die Bibliothek, rechnet `TradeStore._onLibrary` neu und meldet es den Seiten.

## Tests

`test/trade_store_test.dart`, `test/deck_formats_test.dart`, `test/deck_zones_test.dart`, `test/deck_import_real_lists_test.dart`, `test/deck_stats_test.dart`, `test/edh_brackets_test.dart`, `test/deck_folders_test.dart`, `test/deck_screen_test.dart`.
