# Tests

Es gibt drei Ebenen. Eine Pipeline, die sie bei jedem Push ausführt, gibt es im Repository nicht (kein Ordner `.github/workflows`). Geprüft wird vor jedem Release von Hand ([Release](release.md)).

| Ebene | Befehl | Braucht | Umfang |
| --- | --- | --- | --- |
| Statische Prüfung | `flutter analyze` | nichts | Regeln aus `flutter_lints` (`analysis_options.yaml`) |
| Tests ohne Gerät | `flutter test` | nichts | 98 Dateien unter `test/` |
| Integrationstests | `flutter test integration_test/<name>_test.dart -d <gerät>` | Gerät, Emulator oder Simulator | 58 Dateien unter `integration_test/` |
| Sprachprüfung | `python3 tool/l10n_check.py` | Python 3 | [Zweisprachigkeit](sprache.md) |

## Tests ohne Gerät

`flutter test` läuft ohne Netz, ohne Kamera und ohne Gerät. Das geht, weil die Stellen, die ein Gerät brauchen, austauschbar sind:

| Was im Test ersetzt wird | Wie |
| --- | --- |
| Datenbank | `AppDb.at` öffnet eine Datei an beliebigem Ort oder im Speicher ([Datenbank](../daten/datenbank.md)). |
| Netz | Die Dienste nehmen einen `http.Client` entgegen. Tests geben einen eigenen, der vorbereitete Antworten liefert. |
| Mitteilungen und Hintergrundlauf | `AlertDevice` ([Preisalarme](../funktionen/preisalarme.md)) |
| Dateidialog | Statische Felder wie `CsvTransfer.pick` und `SettingsScreen.deliverBackup` |
| Uhrzeit | Parameter `now` an den Methoden, die mit Zeit rechnen |
| Zufall | Parameter `random`, etwa im Zähler für Lebenspunkte |

Beispieldaten liegen unter `test/fixtures`: Ausschnitte der Dateien von Cardmarket, Scryfall und den Yu-Gi-Oh-Quellen sowie echte Decklisten.

### Benennung

Eine Testdatei heißt in der Regel wie die Datei, die sie prüft, mit `_test` am Ende. Das trifft auf 45 der 130 Dateien unter `lib/` zu. Die übrigen Tests prüfen ein Thema quer durch mehrere Dateien und heißen nach dem Thema, etwa `handel_bibliothek_test.dart` oder `backup_roundtrip_test.dart`.

### Tests, die den Code gegen sich selbst prüfen

Einige Tests sichern Regeln ab, die sonst nur im Kopf wären:

| Test | Regel |
| --- | --- |
| `app_info_test.dart` | Die Version in `pubspec.yaml` und `appVersion` sind gleich. |
| `network_info_test.dart` | Jeder Server, den der Code anspricht, steht auf der Seite „Datenverkehr“. |
| `backup_roundtrip_test.dart` | Jeder Schlüssel in `meta` steht in `settingKeys` oder `notSaved`. Eine Sicherung kommt vollständig zurück. |

### Den Scan ohne Kamera prüfen

Die Regeln des Scans sind reine Funktionen über Text und Kandidaten und lassen sich ohne Bild prüfen. Welche Tests welche Regel halten, steht unter [Wann ein Ergebnis sicher ist](../scan/sicher.md).

## Integrationstests

Integrationstests laufen in der echten App auf einem Gerät, Emulator oder Simulator:

```bash
flutter test integration_test/rundgang_test.dart -d <gerät>
```

Sie sind keine Suite, die man am Stück laufen lässt. Jeder Test ist ein Werkzeug für eine Frage, und viele warten an Stationen, damit von außen ein Bildschirmfoto gemacht werden kann (im iOS-Simulator mit `xcrun simctl io <gerät> screenshot`, im Android-Emulator mit `adb exec-out screencap -p`).

### Gruppen

| Gruppe | Beispiele | Zweck |
| --- | --- | --- |
| Rundgänge | `rundgang_test`, `echte_daten_test`, `readme_bilder_test` | Alle Bildschirme mit Beispielkarten oder einer Kopie echter Daten ansehen. `readme_bilder_test` erzeugt die Bilder der README. |
| Funktionen | `preisalarm_test`, `verkaufsvorschlag_test`, `deck_ordner_test`, `lebenspunkte_test`, `sicherung_test`, `teilen_test` | Eine Funktion mit Stationen zum Ansehen. |
| Scan | `fototest_test`, `tempo_test`, `einzelscan_tempo_test`, `licht_test`, `druckcode_test`, `mehrfach_test` | Der Scan mit Fotos statt Kamera, auch unter schlechtem Licht. |
| Belastung | `stresstest_test`, `tabwechsel_test`, `wach_test`, `akku_sparen_test` | Schnelle Bedienung durcheinander, Zeit je Reiterwechsel, Wachhalten, Stromsparen. |
| Sprache | `rundgang_test` mit `SPRACHE=en`, `sprachen_test` | Der Rundgang auf Englisch meldet Texte, die noch deutsch aussehen. `sprachen_test` lädt die Sprachpakete beider Spiele und prüft die Suche mit deutschen Namen. |

Was ein Test tut und welche Schalter er kennt, steht im Kommentar an seinem Kopf.

### Kamera-Attrappen

Unter `integration_test/support` liegen die Bausteine, mit denen ein Test die Kamera ersetzt:

| Datei | Aufgabe |
| --- | --- |
| `fake_camera.dart` | Eine Kamera, die eine Bilddatei zeigt und fotografiert und sich merkt, was die Seite bei ihr eingestellt hat. |
| `quiet_camera.dart` | Eine Kamera, die startet, aber nie ein Bild liefert. Sie merkt sich Bildrate und wie oft sie geschlossen wurde. |
| `kamerabild.dart` | Baut aus einem Foto ein Kamerabild im Format des Sensors (NV21). |
| `licht.dart` | Verändert ein Bild wie schlechtes Licht: dunkler, verrauscht, unscharf, mit Schlagschatten. |
| `collage.dart` | Setzt mehrere Fotos zu einem Bild zusammen, für den Mehrfach-Scan. |

### Schalter

Tests und App lesen Schalter, die beim Aufruf mit `--dart-define=NAME=wert` gesetzt werden. Die häufigsten:

| Schalter | Wirkung |
| --- | --- |
| `SPRACHE=en` | Oberfläche auf Englisch |
| `DUNKEL=true` | Dunkle Darstellung |
| `SPIEL=yugioh` | Beispielkarten des anderen Spiels |
| `DB_URL`, `FOTO_URL` | Woher ein Test eine Datenbank oder Fotos holt, meist ein kleiner Server auf dem eigenen Rechner |
| `SCAN_DIAG=true` | Der Scan schreibt Messwerte ins Protokoll |

In `lib/` selbst gibt es vier Schalter: `SCAN_DIAG`, `STROM_DURCHGEHEND` (Android: Bildstrom nicht parken, [Kamera und Stromsparen](../scan/kamera.md)), `TABMESSUNG` (Zeit je Reiterwechsel mitschreiben) und `HASH_URL` (Herkunft der Bild-Hashes, für Tests).

### Fototest

Der Fototest liest echte Fotos von Karten mit ML Kit auf einem Gerät oder Emulator. Die Fotos liegen nicht im Repository:

```bash
python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
adb reverse tcp:8765 tcp:8765
flutter test integration_test/fototest_test.dart -d <gerät>
```

### Android-Emulator

Vor Tests, die den Scan öffnen, die Kamera erlauben, sonst steht die Frage danach im Weg:

```bash
adb shell pm grant com.stovecode.tcg_collector android.permission.CAMERA
```

## Was nicht automatisch geprüft wird

- Erkennung mit einer echten Kamera in der Hand. Die Integrationstests nutzen Fotos.
- Verhalten von Cardmarket in der Webansicht (Anmeldung, Browserprüfung).
- Der Hintergrundlauf der Preisalarme unter den Bedingungen des Betriebssystems. Wann Android und iOS ihn wirklich starten, entscheidet das Gerät.
- Installation eines Updates über eine ältere Version.
