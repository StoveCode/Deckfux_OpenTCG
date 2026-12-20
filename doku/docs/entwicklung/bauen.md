# Bauen

## Abhängigkeiten holen

```bash
flutter pub get
```

Die Pakete und wo der Code sie nutzt, listet die Seite [Pakete](../referenz/pakete.md).

### Geändertes Kamera-Plugin

`pubspec.yaml` ersetzt `camera_avfoundation` durch die Fassung unter `third_party/camera_avfoundation` (`dependency_overrides`). Warum, steht unter [Plattform](../architektur/plattform.md). Wer das Paket `camera` aktualisiert, muss prüfen, ob die geänderte Fassung noch dazu passt.

### Native Bibliotheken

SQLite kommt über das Paket `sqlite3` mit und wird von dessen Bau-Skript ins Paket der App gelegt. Dass das beim Release wirklich geschehen ist, prüft `tool/release_check.sh` ([Release](release.md)).

## Starten

```bash
flutter run                          # Debug, auf Gerät oder Emulator
flutter run --dart-define=SCAN_DIAG=true   # mit Messwerten des Scans im Protokoll
```

Schalter, die beim Bauen gesetzt werden, liest der Code über `bool.fromEnvironment` und `String.fromEnvironment`. In `lib/` sind das nur wenige, etwa `SCAN_DIAG` ([Abstimmen und Warten](../scan/abstimmen.md#diagnose)). Die meisten Schalter gehören den [Integrationstests](tests.md#integrationstests).

## Android

```bash
flutter build apk --release --target-platform android-arm64
```

Die APK liegt danach unter `build/app/outputs/flutter-apk/app-release.apk`.

| Thema | Stand |
| --- | --- |
| Kennung | `com.stovecode.tcg_collector` (`applicationId`) |
| Signatur | Mit `android/key.properties` (nicht im Git) signiert der eigene Schlüssel, sonst der Debug-Schlüssel des Rechners. |
| Java | 17 |

Wer die App selbst baut und weitergibt, braucht einen eigenen Schlüssel: Android installiert ein Update nur über eine ältere Fassung, wenn beide mit demselben Schlüssel signiert sind.

## iOS

```bash
flutter build ios --release
```

Gebaut wird auf einem Mac mit Xcode. `ios/Podfile` legt die Mindestversion fest (`$iOSVersion = '15.5'`) und setzt sie für alle Pods. Der Hintergrundlauf der Preisalarme braucht seinen Namen in `Info.plist` und die Anmeldung in `AppDelegate.swift` ([Plattform](../architektur/plattform.md#lauf-im-hintergrund)).

## Name und Symbol

Der Name der App steht an drei Stellen und muss an allen gleich sein:

| Stelle | Datei |
| --- | --- |
| `appName` | `lib/core/app_theme.dart` |
| `android:label` | `android/app/src/main/AndroidManifest.xml` |
| `CFBundleDisplayName` | `ios/Runner/Info.plist` |

Das Symbol entsteht aus `assets_src`: `fuchs.py` zeichnet den Fuchs als SVG, `build_icons.sh` rechnet daraus die Bilder für Android und iOS.

```bash
sh assets_src/build_icons.sh
```

Kopien und Forks dürfen nicht „Deckfux“ heißen und das Fuchs-Logo nicht nutzen (`TRADEMARKS.md`).

## Version

Die Version steht an zwei Stellen und muss an beiden gleich sein:

- `version: 1.35.1+146` in `pubspec.yaml`. Die Zahl nach dem `+` steigt mit jedem Bau um eins.
- `appVersion = '1.35.1'` in `lib/core/app_theme.dart`.

`test/app_info_test.dart` vergleicht beide. Mit `appVersion` meldet sich die App auch bei den Servern (Kennung `Deckfux/<Version>`).

## Bild-Hashes erzeugen

Der [Bild-Hash](../scan/motiv.md#bild-hash) vergleicht das Motiv einer Karte mit vorberechneten Hashes. Diese Dateien erzeugt ein Skript mit derselben Rechnung wie die App:

```bash
flutter test tool/kartenhashes_test.dart --dart-define=ZIEL=<Ordner> \
    [--dart-define=CACHE=<Ordner für Bilder>] \
    [--dart-define=SPIELE=yugioh,magic] \
    [--dart-define=GRENZE=100]
```

Es liegt unter `tool/` und gehört nicht zu den normalen Tests. Es lädt die Kartenbilder der Quellen, dauert also lange und braucht Netz. `GRENZE` begrenzt die Zahl der Karten für einen Probelauf. Wie die App die fertigen Dateien bezieht, steht unter [Quellen und Aktualisierung](../daten/quellen.md).

## Hilfen für den Emulator

| Skript | Zweck |
| --- | --- |
| `tool/emulator_kamera.py` | Stellt die virtuelle Kamera eines Android-Emulators vor ein Wandposter, damit sich der Scan dort live mit einer Karte prüfen lässt. |
| `tool/emulator_karten.py` | Stellt mehrere Testkarten nacheinander vor die virtuelle Kamera und schreibt mit, was der Scan liest. Braucht eine Fassung der App mit `SCAN_DIAG=true`. |

Aufruf und Voraussetzungen stehen im Kopf der Skripte.
