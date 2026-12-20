# Handel

Der Reiter „Handel“ ist ein Protokoll für Verkäufe und Einkäufe. Gekauft und eingestellt wird auf Cardmarket selbst. Die App kann Bestellungen dort nicht auslesen, der Status wird von Hand gepflegt. Den Zustand hält `TradeStore` in [`trade_store.dart`](../referenz/code/trade.md#trade-store-dart), die Oberfläche ist [`SalesScreen`](../referenz/code/trade.md#sales-screen-dart).

## Datenmodell

Verkäufe und Einkäufe stehen in derselben Tabelle [`sales`](../referenz/datenbankschema.md#sales), unterschieden durch `kind` (`verkauf` oder `einkauf`). Die Klasse dazu ist `Sale`.

| Feld | Bedeutung |
| --- | --- |
| Karte | Version mit Cardmarket-Produkt, bei Einkäufen aus einem Deck auch nur Spiel und Name. |
| Stückzahl, Preis | Der Preisvorschlag ist der Trend, er lässt sich überschreiben. |
| Status | Station des Vorgangs, siehe unten. |
| Käufer, Notiz | Freie Angaben zum Vorgang (`buyer`, `note`). |
| `copy` | Nur Verkauf: die Angaben des Exemplars der Bibliothek, das zum Verkauf steht (Zustand, Sprache, Foil, Seltenheit, Ordner). Leer, wenn die Karte aus der Suche kam. |
| `moved` | Die Exemplare, die dieser Eintrag in der Bibliothek bewegt hat. Damit lässt sich genau das rückgängig machen. |

## Stationen

```mermaid
flowchart LR
    subgraph Verkauf
        direction LR
        v1["vorgemerkt"] --> v2["verkauft"] --> v3["zu_verschicken"] --> v4["verschickt"] --> v5["angekommen"]
    end
    subgraph Einkauf
        direction LR
        e1["vorgemerkt"] --> e2["bestellt"] --> e3["unterwegs"] --> e4["angekommen"]
    end
```

Die Schlüssel stehen in `saleStatuses` und `purchaseStatuses`. Ein Status lässt sich auch zurücksetzen. `setStatus` macht dann rückgängig, was der Eintrag in der Bibliothek bewegt hat.

## Handel und Bibliothek greifen ineinander

`TradeStore.setStatus` bewegt Exemplare der Bibliothek mit.

| Vorgang | Wirkung auf die Bibliothek |
| --- | --- |
| Verkauf verlässt „vorgemerkt“ | Die Karten verlassen die Bibliothek, zuerst das Exemplar, das vorgemerkt wurde (`copy`), nie ein Proxy. |
| Verkauf geht zurück auf „vorgemerkt“ | Genau diese Exemplare liegen wieder dort (`_putBack`). |
| Einkauf kommt an | Die App fragt, ob die Karten in die Bibliothek sollen. Mit Ja gehen sie hinein, mit dem Preis des Einkaufs als Kaufpreis. Die Frage gibt es, weil doppelt zählt, wer die Lieferung ohnehin scannt. |
| Einkauf geht zurück | Die Exemplare verlassen die Bibliothek wieder (`_removeArrived`). |
| Stückzahl ändert sich | Hat der Eintrag schon Karten bewegt, zieht die Bibliothek mit (`setQuantity`). |

Ein Einkauf kann nur dann in die Bibliothek gehen, wenn er eine festgelegte Version hat (`hasVersion`).

### Vormerken und Grenzen

- `offer` merkt ein Exemplar zum Verkauf vor. Steht dasselbe Exemplar schon vorgemerkt in der Liste, wächst dort die Stückzahl.
- `unplanned` und `plannedLimit` verhindern, dass mehr Karten vorgemerkt werden, als echte Exemplare da sind. Proxys zählen nicht.
- Verlässt eine Karte die Bibliothek von Hand, kürzt `trimPlanned` die Vormerkungen auf die Exemplare, die noch da sind. Die Rückfrage vor dem Entfernen sagt das vorher (`plannedBeyond`).
- Was über die Suche vorgemerkt wurde, hängt an keinem Exemplar und bleibt, auch wenn die Karte die Bibliothek verlässt.

## Wege in den Handel

| Weg | Stelle |
| --- | --- |
| Aus dem Kartenblatt der Bibliothek | `offer` |
| Aus der Mehrfachauswahl der Bibliothek | `offerEntries`: je Eintrag alle Exemplare, die noch nicht vorgemerkt sind, ohne Proxys |
| Suche im Handel | [`TradeSearchScreen`](../referenz/code/trade.md#trade-search-screen-dart), `addFromSearch` |
| Fehlende Karten eines Decks | `planPurchase`: Ist die Karte schon vorgemerkt, gilt die größere Stückzahl |
| Verkaufsvorschlag | siehe unten |

## Verkaufsvorschlag

[`sell_suggestions.dart`](../referenz/code/trade.md#sell-suggestions-dart) stellt zusammen, was sich aus der Bibliothek zu verkaufen lohnt: alle Exemplare, die einzeln mindestens einen Betrag wert sind. Den Betrag stellt der Nutzer auf der Seite ein (`sellMin`, in `meta` unter `sell_min`).

Das Ergebnis (`SellSuggestions`) trennt zwei Gruppen:

- **Frei:** Exemplare, die kein Deck braucht.
- **In Decks:** Exemplare, die ein Deck braucht.

Jedes Deck nimmt sich seine Karten dabei für sich aus der ganzen Bibliothek, erst die festgelegten Versionen, dann vom Rest die günstigsten Exemplare. So bleibt die teure Zweitversion frei, während die günstige im Deck steckt. Schon vorgemerkte Karten fehlen im Vorschlag.

## Wants kopieren

`wantBlocks` schreibt die Einkäufe als Text für die Wants-Liste von Cardmarket: Anzahl und Name, auf Wunsch mit Set in Klammern, in Blöcken zu höchstens 150 Zeilen und je Spiel ([`copy_dialogs.dart`](../referenz/code/trade.md#copy-dialogs-dart)). Kopiert wird nur, was noch vorgemerkt ist. Bestelltes und Angekommenes stünde sonst wieder als gesucht in den Wants.

## Preisalarme

Die Glocke oben im Handel führt zu den [Preisalarmen](preisalarme.md) und zeigt, wie viele erreicht und noch ungesehen sind.

## Tests

`test/trade_store_test.dart`, `test/trade_screen_test.dart`, `test/handel_bibliothek_test.dart`, `test/sell_suggestions_test.dart`.
