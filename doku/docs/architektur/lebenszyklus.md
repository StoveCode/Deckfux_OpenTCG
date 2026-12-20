# Start und Lebenszyklus

Alles auf dieser Seite steht in [`lib/main.dart`](../referenz/code/lib.md#main-dart), wenn nichts anderes genannt ist.

## Vom Start zum ersten Bild

```mermaid
sequenceDiagram
    autonumber
    participant OS as Android / iOS
    participant M as main()
    participant DB as AppDb
    participant A as TcgCollectorApp
    participant H as HomeShell
    OS->>M: App wird gestartet
    M->>M: nur Hochformat erlauben
    M->>DB: AppDb.open()
    DB-->>M: Datei offen, Schema und neue Spalten angelegt
    M->>M: Protokoll des Wachhaltens an die Datenbank binden
    M->>M: IncomingFiles.prime() (mit Datei geöffnet?)
    M->>A: runApp(TcgCollectorApp)
    A->>A: AppSettings aus der Tabelle meta lesen
    alt Sprache noch nicht gewählt
        A->>A: LanguageScreen
    else Spiele noch nicht gewählt
        A->>A: GamesScreen
    else
        A->>H: HomeShell mit Datenbank und Einstellungen
        H->>H: Dienste bauen, _refresh() anstoßen
    end
```

1. `main()` legt das Hochformat fest. Der Kartenrahmen des Scans ist nur dafür ausgelegt.
2. `AppDb.open()` öffnet die SQLite-Datei und bringt das Schema auf den aktuellen Stand ([Datenbank](../daten/datenbank.md#schema-und-anderungen)). Das geschieht vor dem ersten Bild, weil schon die Einstellungen aus der Datenbank kommen.
3. `IncomingFiles.prime()` fragt die native Seite, ob die App mit einer geteilten Sammlung geöffnet wurde. Wenn ja, beginnt `HomeShell` in der Bibliothek statt im Scan.
4. `TcgCollectorApp` baut `MaterialApp` und hört auf `AppSettings`. Ändern sich Sprache oder Aussehen, baut sich die ganze Oberfläche neu.
5. Beim ersten Start kommt erst `LanguageScreen`, dann `GamesScreen`. Erst danach entsteht `HomeShell`.

## Die fünf Reiter

`HomeShell` zeigt fünf Reiter in einem `IndexedStack`: Scan (0), Bibliothek (1), Decks (2), Handel (3) und Cardmarket (4). Alle fünf Bildschirme bleiben am Leben, sichtbar ist immer einer.

Damit ein Wechsel des Reiters nicht alle fünf neu aufbaut, hält `_screen()` das Widget eines verdeckten Reiters fest, solange sich das, wovon es abhängt, nicht ändert. Flutter überspringt dann seinen Aufbau. Ändern sich die Daten, zeichnen die Bildschirme von selbst neu, weil sie auf ihre Dienste hören ([Zustand und Dienste](zustand.md)). Kommt der Aufbau von außen (neue Sprache, neues Aussehen), verwirft `didUpdateWidget` alle gehaltenen Widgets.

Unter den Reitern liegt unsichtbar, ein Pixel groß, die `RarityProbe`: eine zweite Webansicht, die bei Cardmarket die Seltenheit von Yu-Gi-Oh-Versionen nachschlägt ([Cardmarket-Reiter](../funktionen/cardmarket.md#seltenheit-lernen)). Sie ruht, solange der Scan oder der Cardmarket-Reiter vorn ist.

Die Zurück-Taste von Android blättert im Cardmarket-Reiter erst im Browser zurück und führt sonst zum Scan (`PopScope` in `build`). Läuft in Bibliothek oder Handel gerade eine Auswahl, beendet die Taste nur die Auswahl: Flutter ruft bei einem Zurück jedes `PopScope` der Seite auf, deshalb melden beide Bildschirme der Shell über `_librarySelecting` und `_salesSelecting`, dass sie die Taste selbst verbrauchen (seit 1.35.1).

## Was von selbst läuft

`_refresh()` ist die eine Stelle, die alles Fällige nachlädt. Die Schritte laufen nacheinander, und ein laufender Durchgang wird nicht doppelt gestartet (`_refreshing`).

```mermaid
flowchart LR
    A["CardLookup.warmUp()<br/>Preise, Katalog, Kartendaten,<br/>Bild-Hashes, Bannlisten"] --> B["ScanSession.reload()<br/>Werte der Bibliothek neu rechnen"]
    B --> C["mapMissingProducts()<br/>fehlende Cardmarket-Produkte zuordnen"]
    C --> D["Preisalarme prüfen<br/>und ansagen"]
    D --> E["Kartenbilder weiterladen,<br/>nach neuer Version sehen"]
```

| Auslöser | Stelle im Code | Bemerkung |
| --- | --- | --- |
| Start der App | `initState` | Sofort nach dem Bau der Dienste. |
| Rückkehr aus dem Hintergrund | `didChangeAppLifecycleState` | Nur wenn die App wirklich weg war (`hidden` oder `paused`). Eine Rückfrage des Systems oder die Mitteilungszentrale zählen nicht, sonst würde ein offenes Blatt zuklappen. |
| Stündlich | `Timer.periodic(Duration(hours: 1))` | Nur solange die App vorn ist. |

Ob dabei wirklich etwas aus dem Netz geladen wird, entscheidet nicht `_refresh()`, sondern jede Quelle selbst nach ihrer eigenen Frist ([Datenquellen](../daten/quellen.md)). `warmUp()` in [`card_lookup.dart`](../referenz/code/data.md#card-lookup-dart) lädt nur für die gewählten Spiele und schluckt Fehler: Ohne Netz bleibt alles still, und der Scan versucht es später selbst noch einmal.

Zwei weitere Abläufe hängen an Änderungen statt an der Uhr:

- **Wertverlauf.** Jede Änderung der Bibliothek stößt `_noteValue()` an. Ein Timer von zwei Sekunden sorgt dafür, dass beim Scannen vieler Karten nur einmal am Ende geschrieben wird ([Wertverlauf](../funktionen/wert.md)).
- **Prüfung im Hintergrund.** `_syncBackgroundCheck()` schaltet den Hintergrundlauf des Betriebssystems nur ein, solange mindestens ein Preisalarm wartet ([Preisalarme](../funktionen/preisalarme.md)).

## Löschen und Wiederherstellen

„Alle Daten löschen“ und das Einlesen einer Sicherung bauen die gesamte Oberfläche ab und wieder auf, wie bei einem Neustart:

1. `_erasing = true` zeigt nur eine leere Fläche mit Ladekreis. Damit sind alle Dienste abgebaut und keiner schreibt mehr in die Datenbank.
2. Beim Löschen leert `eraseAllData` die Datenbank ([`app_reset.dart`](../referenz/code/core.md#app-reset-dart)). Nach einer Sicherung entfällt dieser Schritt.
3. Ein neues `AppSettings` liest die Einstellungen frisch, und die App baut sich wieder auf. Nach dem Löschen beginnt sie wie beim ersten Start mit der Frage nach der Sprache.

So gilt nach einer Sicherung alles sofort, auch Werte, die ein Bildschirm nur beim Öffnen liest.

## Wachhalten des Bildschirms

Solange der Scan vorn ist, sperrt sich das Gerät nicht von selbst (`KeepAwakeWhile` um den `ScanScreen`). Das gilt nicht für die anderen Reiter und nicht, wenn die Kamera im Modus „Akku sparen“ ruht. Was das Wachhalten erlebt, schreibt `KeepAwake.record` mit seinen letzten Zeilen in die Tabelle `meta`, damit sich nach einer Meldung vom Gerät nachlesen lässt, was geschehen ist ([`keep_awake.dart`](../referenz/code/core.md#keep-awake-dart)).
