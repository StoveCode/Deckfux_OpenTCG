# Entwicklung

Dieser Abschnitt richtet sich an alle, die am Code arbeiten: bauen, prüfen, erweitern, veröffentlichen.

## Voraussetzungen

| Was | Stand im Repository | Beleg |
| --- | --- | --- |
| Dart | `^3.10.7` | `pubspec.yaml`, `environment` |
| Flutter | `>=3.38.4` | `pubspec.lock`, `sdks` |
| Android | Java 17, SDK-Stufen wie von Flutter vorgegeben | `android/app/build.gradle.kts` |
| iOS | ab iOS 15.5, Xcode und CocoaPods | `ios/Podfile` (`$iOSVersion`) |

Einen Server, ein Konto oder Schlüssel für eine Schnittstelle braucht die App nicht. Alle Quellen sind ohne Anmeldung erreichbar ([Quellen und Aktualisierung](../daten/quellen.md)).

## In fünf Minuten

```bash
git clone https://github.com/StoveCode/Deckfux_OpenTCG.git
cd Deckfux_OpenTCG
flutter pub get
flutter analyze
flutter test
flutter run            # auf einem angeschlossenen Gerät oder Emulator
```

Die Kartendaten sind nicht Teil des Repositorys. Die App lädt sie beim ersten Gebrauch selbst, die Tests bringen ihre Beispieldaten unter `test/fixtures` mit.

## Wegweiser

| Ich möchte | Seite |
| --- | --- |
| die App bauen, Name oder Symbol ändern | [Bauen](bauen.md) |
| prüfen, ob meine Änderung etwas kaputt macht | [Tests](tests.md) |
| einen Text ergänzen | [Zweisprachigkeit](sprache.md) |
| wissen, wie Code hier aussieht | [Konventionen](konventionen.md) |
| eine Version veröffentlichen | [Release](release.md) |
| diese Dokumentation ändern oder starten | [Diese Dokumentation](doku.md) |

## Typische Erweiterungen

| Aufgabe | Wo anfangen | Was nicht vergessen |
| --- | --- | --- |
| Neue Einstellung | `AppSettings`, `settings_screen.dart` | Schlüssel in `BackupExtras` eintragen ([Einstellungen](../funktionen/einstellungen.md#einstellungen-und-sicherung)) |
| Neue Spalte oder Tabelle | `AppDb._schema` und die Liste der Ergänzungen | Auch bestehende Datenbanken müssen sie bekommen ([Datenbank](../daten/datenbank.md#schema-und-anderungen)) |
| Neue Verbindung ins Netz | `ApiClient`, `HostPause` | Eintrag in `network_info.dart`, sonst scheitert `network_info_test` ([Netz und Rücksicht](../daten/netz.md)) |
| Neuer Text | `tr('Deutsch', 'English')` | `python3 tool/l10n_check.py` ([Zweisprachigkeit](sprache.md)) |
| Neue Regel im Scan | `CardLookup`, die Resolver | Die Regel für „sicher“ gilt weiter ([Wann ein Ergebnis sicher ist](../scan/sicher.md)) |
| Neues Feld in der Sicherung | `app_backup.dart` | Version der Datei und ältere Dateien bedenken ([Sicherung](../daten/sicherung.md)) |

## Beiträge und Lizenz

Der Code steht unter der PolyForm Noncommercial License 1.0.0. Der Quellcode ist öffentlich, die Nutzung ist auf nicht-kommerzielle Zwecke beschränkt. Maßgeblich sind die Dateien `LICENSE`, `NOTICE`, `TRADEMARKS.md` und `CONTRIBUTING.md` im Repository. Diese Seite fasst sie nicht zusammen, damit nichts auseinanderläuft.
