# Einstellungen

Einstellungen sind Einträge der Tabelle [`meta`](../referenz/datenbankschema.md#meta), einer Schlüssel-Wert-Tabelle. Es gibt keine zweite Ablage wie `SharedPreferences`. Gelesen und geschrieben werden sie über `AppSettings` in [`app_settings.dart`](../referenz/code/core.md#app-settings-dart), die Scan-Einstellungen der Kamera zusätzlich über `ScanPrefs` in [`scan_prefs.dart`](../referenz/code/scan.md#scan-prefs-dart). Die Oberfläche steht in [`settings_screen.dart`](../referenz/code/settings.md#settings-screen-dart).

## Aufbau der Seite

Die Startseite der Einstellungen zeigt Kategorien, jede öffnet eine Unterseite (`_open`).

| Kategorie | Unterseite im Code | Inhalt |
| --- | --- | --- |
| Sprache | `_language` | Sprache der Oberfläche |
| Spiele | `_games` | Magic, Yu-Gi-Oh oder beide, anderes Spiel ausblenden |
| Darstellung | `_appearance` | Hell, dunkel oder wie das Gerät |
| Scan | `_scan` | Verhalten nach dem Scan, Kamera, Scan-Protokoll |
| Kartendaten | `_data` | Pakete laden, aktualisieren, löschen, Bannlisten |
| Kartenbilder | [`images_screen.dart`](../referenz/code/settings.md#images-screen-dart) | Bilder bei Bedarf oder vorab |
| Cardmarket-Preise | `_prices` | Preisart, Stand, neu laden |
| Sicherung und Löschen | `_backup` | Exportieren, importieren, alle Daten löschen |
| Über Deckfux | `_about` | Version, Update, Lizenzen, Datenverkehr |

`SettingsPage` (`cardData`, `scan`) erlaubt anderen Stellen der App, die Einstellungen gleich auf einer Unterseite zu öffnen, etwa vom Hinweis „Kartendaten laden“ aus.

Jede Zeile sagt in wenigen Worten, was sie tut. Lange Erklärungen unter den Gruppen gibt es absichtlich nicht ([Konventionen](../entwicklung/konventionen.md)).

## Schlüssel

Vorgabe heißt: der Wert, der gilt, solange nichts gespeichert ist.

### App

| Schlüssel | Vorgabe | Bedeutung |
| --- | --- | --- |
| `app_language` | keine, Wahl beim ersten Start | Sprache der Oberfläche ([Zweisprachigkeit](../entwicklung/sprache.md)) |
| `app_games` | keine, Wahl beim ersten Start | Gewählte Spiele |
| `hide_other_games` | an | Karten, Decks und Handel des abgewählten Spiels ausblenden |
| `theme_mode` | wie das Gerät | `light`, `dark` oder System |
| `library_album` | aus | Bibliothek als Album statt als Liste |
| `library_sort` | `neu` | Sortierung der Bibliothek |
| `preisart` | `trend` | Welcher Preis gilt: Trend oder niedrigster Preis ([Preise](../daten/preise.md)) |

### Scan

| Schlüssel | Vorgabe | Bedeutung |
| --- | --- | --- |
| `scan_automatik` | an | Sicher erkannte Karten sofort übernehmen |
| `scan_keine_rueckfragen` | aus | Auch unsichere Karten übernehmen, mit der wahrscheinlichsten Version |
| `scan_nur_scannen` | aus | Nichts in die Bibliothek legen |
| `mtg_ask_foil` | aus | Magic: nach Foil fragen |
| `ygo_ask_version` | aus | Yu-Gi-Oh: nach der Seltenheit fragen, wenn das Set mehrere hat |
| `scan_akku_sparen` | aus | Seltener lesen, nach 45 Sekunden ohne Karte ruhen |
| `scan_4k` | aus | Höhere Auflösung der Kamera |
| `scan_autozoom`, `scan_autofocus`, `scan_autohelligkeit` | an | Automatik der Kamera |
| `multi_scan` | aus | Mehrfach-Scan |
| `multi_full_res`, `multi_selbst_ausloesen`, `multi_fokusreihe` | an | Foto des Mehrfach-Scans |
| `scan_target` | Bibliothek | Wohin der Scan legt |

Was die Schalter im Scan bewirken, steht unter [Übernehmen und Ziel](../scan/uebernehmen.md), [Kamera und Stromsparen](../scan/kamera.md) und [Mehrere Karten](../scan/mehrere.md).

### Kartenbilder

| Schlüssel | Bedeutung |
| --- | --- |
| `images_wanted` | Was vorab geladen werden soll (Spiele oder einzelne Sets) |
| `images_wifi_only` | Vorab nur im WLAN laden |
| `images_paused` | Vom Nutzer angehalten |

Einzelheiten unter [Kartenbilder](../daten/bilder.md).

## Spiele wählen und ausblenden

Die Wahl der Spiele steuert `activeGames`. Ist vom abgewählten Spiel noch etwas da (Karten, Decks, Handel oder geladene Kartendaten), zeigt die Seite zusätzlich den Schalter zum Ausblenden. Ausgeblendetes zählt nirgends mit, gelöscht wird nichts: Schalter aus oder Spiel wieder wählen, und alles ist wieder da.

## Kartendaten und Preise laden

Die Seite „Kartendaten“ bedient `CardData` und `Legality`, die Seite „Cardmarket-Preise“ `CardmarketData` ([Quellen und Aktualisierung](../daten/quellen.md)).

- „Alle laden“ und „Alle aktualisieren“ laufen als Folge von Schritten (`_runAll`). Scheitert ein Paket, gehen die übrigen weiter, am Ende steht, was nicht geklappt hat.
- Der Lauf geht weiter, wenn man die Einstellungen verlässt.
- Während eines Downloads bleibt der Bildschirm an (`KeepAwake.during`).
- Fehler stehen auf der Seite, auf der sie entstanden, und in Worten statt als Ausnahme (`_why`): „keine Verbindung“ oder „Server antwortet mit 503“.

## Sicherung und Löschen

- **Exportieren:** `exportAppBackup` schreibt eine JSON-Datei und übergibt sie dem Teilen-Dialog des Systems.
- **Importieren:** Die Datei wird erst geprüft, dann gefragt: „Ersetzen“ oder „Dazu“. Auf einem leeren Gerät entfällt die Frage. Der Import läuft ganz oder gar nicht. Bringt die Sicherung Einstellungen mit, baut sich die Oberfläche danach neu auf (`onRestored`).
- **Alle Daten löschen:** `eraseAllData` in [`app_reset.dart`](../referenz/code/core.md#app-reset-dart) leert alle Tabellen, gibt mit `VACUUM` den Platz frei, löscht Kartenbilder, Scan-Protokoll, die Cookies der Cardmarket-Webansicht und weitere Dateien der App im Zwischenspeicher. Die Datenbank wird geleert, nicht gelöscht, weil der Hintergrundlauf der Preisalarme dieselbe Datei über ihren Pfad öffnet. Danach beginnt die App wie beim ersten Start.

Format und Regeln der Datei stehen unter [Sicherung](../daten/sicherung.md).

## Über Deckfux

- **Update-Prüfung:** `UpdateCheck` in [`update_check.dart`](../referenz/code/core.md#update-check-dart) fragt höchstens einmal am Tag bei GitHub nach der neuesten Version. Auf dem iPhone ist die Prüfung ganz aus.
- **Datenverkehr:** [`network_info.dart`](../referenz/code/settings.md#network-info-dart) listet jede Verbindung, die die App aufbaut, mit Ziel, Zeitpunkt und Inhalt. Der Test `test/network_info_test.dart` vergleicht die Server dieser Liste mit denen im Code ([Netz und Rücksicht](../daten/netz.md)).

## Erster Start

Vor der Startseite fragt die App nacheinander nach Sprache ([`LanguageScreen`](../referenz/code/settings.md#language-screen-dart)) und Spielen ([`GamesScreen`](../referenz/code/settings.md#games-screen-dart)). `main.dart` entscheidet das mit `AppSettings.languageChosen` und `gamesChosen`: erst die Sprache, dann die Spiele, dann `HomeShell`.

## Einstellungen und Sicherung

Jeder Eintrag, den die App in `meta` schreibt, steht entweder in `BackupExtras.settingKeys` (geht in die Sicherung) oder in `BackupExtras.notSaved` (bleibt bewusst draußen, mit Grund im Kommentar). `test/backup_roundtrip_test.dart` vergleicht das mit dem Code. Ein neuer Schlüssel ohne Eintrag in einer der beiden Listen lässt diesen Test scheitern.

!!! tip "Neue Einstellung anlegen"
    1. Schlüssel und Vorgabe in `AppSettings` (oder `ScanPrefs`) ergänzen.
    2. Zeile auf der passenden Unterseite in `settings_screen.dart` ergänzen, Texte mit `tr('Deutsch', 'English')`.
    3. Schlüssel in `BackupExtras.settingKeys` oder `notSaved` eintragen.
    4. Test ergänzen und `flutter test` laufen lassen.

## Tests

`test/settings_and_library_test.dart`, `test/games_choice_test.dart`, `test/language_test.dart`, `test/backup_roundtrip_test.dart`, `test/network_info_test.dart`.
