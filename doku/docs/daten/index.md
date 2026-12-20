# Daten

Deckfux arbeitet mit zwei Arten von Daten, die in derselben Datenbank liegen, aber ganz verschieden behandelt werden.

| | Daten des Nutzers | Geladene Daten |
| --- | --- | --- |
| Was | Bibliothek, Ordner, Decks, Verkäufe und Einkäufe, Preisalarme, Wertverlauf, Einstellungen | Kartendaten beider Spiele, Preise und Katalog von Cardmarket, Bannlisten, Bild-Hashes |
| Herkunft | Eingaben und Scans | Öffentliche Quellen im Netz |
| Bei Verlust | Unersetzlich | Jederzeit neu ladbar |
| In der Sicherung | Ja | Nein |
| Bei „Alle Daten löschen“ | Wird gelöscht | Wird gelöscht |

Diese Trennung erklärt viele Entscheidungen im Code: Ein Eintrag der Bibliothek trägt seine Karte als JSON in sich und verweist nicht auf eine Zeile der Kartendaten. So bleibt die Bibliothek lesbar, auch wenn Kartendaten fehlen, neu geladen oder ersetzt werden.

## Seiten in diesem Abschnitt

| Seite | Inhalt |
| --- | --- |
| [Datenbank](datenbank.md) | Die SQLite-Datei, das Schema und wie es sich ändert, Isolates, Transaktionen, die Tabelle `meta`. |
| [Datenquellen und Aktualisierung](quellen.md) | Jede Quelle mit Adresse, Frist und Auslöser. |
| [Kartendaten](kartendaten.md) | Wie Magic- und Yu-Gi-Oh-Karten abgelegt sind, deutsche Namen, Zuordnung zu Cardmarket. |
| [Preise](preise.md) | Die Preisdateien, welcher Preis gilt, Foil, Verlauf. |
| [Netz und Abruflimits](netz.md) | Alle Adressen, die Abstände zwischen Abrufen und was nach einer Abweisung geschieht. |
| [Kartenbilder](bilder.md) | Laden bei Bedarf und vorab, der Speicher auf dem Gerät. |
| [Sicherung](sicherung.md) | Aufbau der Sicherungsdatei und was beim Einlesen passiert. |

Alle Tabellen und Spalten stehen, aus dem Code erzeugt, im [Datenbankschema](../referenz/datenbankschema.md).
