# Preisalarme

Ein Preisalarm meldet, wenn eine Karte einen Wunschpreis erreicht. Alles geschieht auf dem Gerät: Es gibt keinen Server, der Preise beobachtet. Der Code liegt in `lib/alerts`.

## Modell

Ein `PriceAlert` ([`price_alerts.dart`](../referenz/code/alerts.md#price-alerts-dart), Tabelle [`price_alerts`](../referenz/datenbankschema.md#price_alerts)) gehört zu genau einem Produkt bei Cardmarket und trägt einen Wunschpreis.

| Feld | Bedeutung |
| --- | --- |
| Produkt, Foil | Die Karte, bei Magic wahlweise ihr Foil-Preis. |
| `target` | Der Wunschpreis. |
| `above` | Richtung. Sie ergibt sich beim Stellen aus dem Preis von damals: Liegt der Wunschpreis darüber, wartet der Alarm aufs Steigen, sonst aufs Fallen. |
| `told` | Wer vom Erreichen schon erfahren hat: `0` niemand, `1` eine Mitteilung des Systems, `2` ein Hinweis in der offenen App. |

Regeln:

- Der Alarm meldet sich **einmal**. Ein erreichter Alarm wartet erst wieder, wenn ein neuer Wunschpreis gestellt wird (`put`).
- Es zählt der Preis aus der Preisdatei von Cardmarket in der gewählten Preisart (`PriceAlerts.pick`), dieselbe Regel wie beim Wert in der Bibliothek ([Preise](../daten/preise.md)). Null oder 0 heißt „kein Preis“.
- `hit` lässt einen halben Cent Spielraum, um Rundungen abzufangen.
- Alarme eines ausgeblendeten Spiels ruhen. Sie stehen nicht in den Listen und werden nicht geprüft.

## Prüfung in der App

Nach jedem Laden der Preise ruft die App `PriceAlerts.check`. Erreichte Alarme erscheinen als Hinweis in der offenen App. Die Glocke im Reiter „Handel“ und ein Punkt am Reiter zeigen, wie viele erreicht und noch ungesehen sind. `markSeen` setzt das zurück, sobald die Seite „Preisalarme“ ([`AlertsScreen`](../referenz/code/alerts.md#alerts-screen-dart)) offen war.

## Prüfung im Hintergrund

Damit ein Alarm auch dann meldet, wenn die App zu ist, startet das Betriebssystem in Abständen einen kurzen Lauf ohne Oberfläche ([`alert_service.dart`](../referenz/code/alerts.md#alert-service-dart), [`alert_check.dart`](../referenz/code/alerts.md#alert-check-dart)). Wann und wie oft, steht unter [Plattform](../architektur/plattform.md#lauf-im-hintergrund).

```mermaid
sequenceDiagram
    participant OS as Android oder iOS
    participant Lauf as alertBackgroundMain
    participant CM as Cardmarket (Preisdatei)
    participant DB as Datenbank
    OS->>Lauf: startet eine unsichtbare Instanz
    Lauf->>DB: wartende Alarme und gemerktes ETag lesen
    Lauf->>CM: Anfrage mit ETag
    alt Datei unverändert
        CM-->>Lauf: 304
        Note over Lauf: Ende nach einer Anfrage
    else neue Datei
        CM-->>Lauf: Preisdatei
        Lauf->>Lauf: im Vorbeigehen lesen,<br/>nur Preise der Alarm-Karten merken
        Lauf->>DB: checkAgainst, ETag merken,<br/>Preise in den Verlauf schreiben
        Lauf->>OS: lokale Mitteilung für erreichte Alarme
    end
```

Der Lauf ist absichtlich leicht:

- Er fragt zuerst nur, ob sich die Preisdatei geändert hat. Cardmarket legt sie einmal am Tag neu ab, an allen anderen Läufen ist nach einer Anfrage Schluss.
- Eine neue Datei liest er im Vorbeigehen und merkt sich nur die Preise der Karten mit Alarm. Die Datei wird dabei nicht in die Datenbank eingelesen (`checkAgainst`). Die Tabelle der Preise füllt erst die App selbst, wenn sie die Preise lädt.
- Die gelesenen Preise schreibt er in den Preisverlauf (`ValueHistory.notePrices`), damit der Verlauf auch an Tagen weitergeht, an denen die App zu bleibt.
- Das ETag, gegen das zuletzt geprüft wurde, steht je Spiel in `meta` (`alert_etag_…`).

`alertMessages` baut die Mitteilung: bis zu drei Alarme einzeln, mehr in einer Zeile zusammen.

### An- und Abmelden

Der Lauf ist nur beim Gerät angemeldet, solange ein Alarm wartet. `main.dart` gleicht das nach jeder Änderung ab (`_syncBackgroundCheck`), der Stand steht in `meta` unter `alerts_background`.

### Mitteilungen

Die Erlaubnis für Mitteilungen erfragt die App mit dem ersten gestellten Alarm und danach nicht wieder von selbst (`alerts_asked`). Ohne Erlaubnis bleibt es bei den Hinweisen in der App. Die Seite „Preisalarme“ sagt dann, dass Mitteilungen aus sind.

`AlertDevice` ist eine eigene Schicht für alles, was die Alarme vom Gerät brauchen. Tests ersetzen sie und kommen so ohne Gerät aus. Jeder Aufruf von `SystemAlertDevice` fängt seine Fehler.

## Bedienung

| Stelle | Aufgabe |
| --- | --- |
| [`alert_sheet.dart`](../referenz/code/alerts.md#alert-sheet-dart) | Blatt „Preisalarm“ zu einer Karte: Wunschpreis eingeben, ändern oder löschen. Darunter steht der Preisverlauf, sobald es einen gibt. |
| [`alerts_screen.dart`](../referenz/code/alerts.md#alerts-screen-dart) | Seite „Preisalarme“: oben, was erreicht ist, darunter, was wartet. Einen Alarm stellt man dort über die Suche oder in der Bibliothek an der Karte. |

## Sicherung

Alarme stehen in der [Sicherungsdatei](../daten/sicherung.md). Beim Import mit „Dazu“ kommen nur Alarme für Karten hinzu, die noch keinen haben. Erreichte Alarme melden sich nach dem Import nicht noch einmal.

## Tests

`test/price_alerts_test.dart`, `test/price_alert_screens_test.dart`.
