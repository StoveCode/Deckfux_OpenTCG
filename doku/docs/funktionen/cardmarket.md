# Cardmarket-Reiter

Der fünfte Reiter zeigt cardmarket.com in einer Webansicht. Der Nutzer meldet sich dort selbst an, kauft und verkauft dort selbst. Die App benutzt keine Schnittstelle von Cardmarket und liest keine Kontodaten. Der Code liegt in [`cardmarket_tab.dart`](../referenz/code/cardmarket.md#cardmarket-tab-dart) und [`rarity_probe.dart`](../referenz/code/cardmarket.md#rarity-probe-dart).

## Was die App mit der Seite tut

| Tut die App | Tut die App nicht |
| --- | --- |
| eine Adresse laden (Produktseite, Wants, Startseite) | Formulare ausfüllen oder absenden |
| vor und zurück blättern | Inhalte der Seite auslesen, außer den zwei Angaben unten |
| Adresse und Titel einer Produktseite lesen | Zugangsdaten sehen oder speichern |

Gelesen werden nur zwei Dinge, und nur von Produktseiten, die die App selbst über ihre Produktnummer geöffnet hat: die Adresse, zu der Cardmarket weiterleitet, und der Titel der Seite.

Beleg im Code: Beide Webansichten rufen nur `getTitle` auf und werten die Adresse der Navigation aus. Es gibt keinen Aufruf von `runJavaScript` und keinen JavaScript-Kanal zur Seite.

## Navigation aus der App

`CardmarketNavigator` verbindet die übrigen Bereiche mit dem Reiter.

```mermaid
sequenceDiagram
    participant X as Bibliothek, Deck oder Handel
    participant N as CardmarketNavigator
    participant H as HomeShell
    participant W as Webansicht
    X->>N: open(Adresse)
    N->>H: onShowTab
    H->>H: Reiter 4 nach vorn,<br/>offene Seiten schließen
    N->>W: Adresse laden
    W-->>N: onProductLanded(Produkt, Adresse, Titel)
```

`showOnCardmarket` in [`deck_search_screen.dart`](../referenz/code/trade.md#deck-search-screen-dart) ist der gemeinsame Einstieg: Reiter wechseln und alle Seiten schließen, die über der Startseite liegen. Die Adressen baut `CardmarketUrls`.

Die Zurück-Taste von Android blättert im Reiter erst im Browser zurück ([Start und Lebenszyklus](../architektur/lebenszyklus.md)). Am iPhone tut das Wischen vom linken Rand dasselbe. Ein Dateifeld einer Seite öffnet unter Android die Dateiauswahl; am iPhone zeigt die Webansicht sie von selbst (`cardmarketPlatformExtras` in `cardmarket_tab.dart`, seit 1.35.1).

## Seltenheit lernen

Bei Yu-Gi-Oh führt Cardmarket dieselbe Karte im selben Set oft in mehreren Versionen, je Seltenheit eine, mit eigener Produktnummer und eigenem Preis. Die Preisdatei nennt die Seltenheit nicht. Sie steht aber in der Adresse und im Titel der Produktseite:

- Adresse: `…/YuGiOh/Products/Singles/Set/Name-V1-Ultra-Rare`
- Titel: „Set - Name (V.4 - Platinum Secret Rare) - Singles“

`CardmarketUrls.versionOf` liest daraus Version und Seltenheit. Die Adresse zählt nur, wenn ihr Name zum Namen des geöffneten Produkts passt, sonst ist der Nutzer inzwischen woanders. Das Ergebnis steht in der Tabelle [`cm_versions`](../referenz/datenbankschema.md#cm_versions). Danach kann die App einem Exemplar mit bekannter Seltenheit das richtige Produkt und damit den richtigen Preis zuordnen (`ScanSession.unknownVersions`).

### Zwei Wege

| Weg | Wann |
| --- | --- |
| Im Reiter | Immer wenn eine über ihre Nummer geöffnete Produktseite geladen ist (`onProductLanded`). |
| `RarityProbe` | Von selbst im Hintergrund, seit 1.21.4. |

`RarityProbe` ist eine zweite, unsichtbare Webansicht: ein Pixel groß, unter den Seiten der App, mit denselben Cookies wie der Reiter. Sie besteht nur, solange es etwas abzufragen gibt.

Regeln:

- Geöffnet werden nur Produktseiten von Versionen, die zu einem Eintrag mit Seltenheit gehören und deren Seltenheit die App noch nicht kennt.
- Gelesen werden wie im Reiter nur Adresse und Titel.
- Sie ruht, solange der Scan oder der Cardmarket-Reiter vorn ist.
- Zeigt Cardmarket seine Browserprüfung, leitet die Seite nicht weiter. Der Durchgang endet dann, ohne einen Versuch zu zählen. Der nächste kommt erst, nachdem der Reiter wieder offen war (`cardmarketVisits`), denn die Prüfung kann nur der Nutzer dort lösen.
- Leitet die Seite weiter, ohne dass die Adresse eine Seltenheit nennt, zählt das als Versuch. Je Version gibt es höchstens zwei.

## Alle Daten löschen

„Alle Daten löschen“ in den Einstellungen leert auch die Cookies der Webansicht. Die Anmeldung bei Cardmarket ist danach weg ([Einstellungen](einstellungen.md)).

## Grenzen

- Ob die Version gelernt wird, hängt davon ab, dass Cardmarket Adresse und Titel so aufbaut wie oben. Ändert Cardmarket das, bleibt die Seltenheit offen, falsch zugeordnet wird nichts.
- Bestellungen und Angebote sieht die App nicht. Der [Handel](handel.md) wird deshalb von Hand gepflegt.

## Tests

`test/ygo_rarity_test.dart` prüft unter anderem `CardmarketUrls.versionOf`.
