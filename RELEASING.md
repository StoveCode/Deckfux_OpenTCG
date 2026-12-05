# Ein Release machen

Neue Versionen erscheinen als Release auf GitHub. Die App sieht auf Android
einmal am Tag unter
`https://api.github.com/repos/StoveCode/Deckfux_OpenTCG/releases/latest`
nach und bietet die angehängte APK an. Auf dem iPhone fragt sie nicht und
zeigt keine Updates an. Das klappt erst, wenn das
Repository öffentlich ist.

## Einmalig: der Schlüssel

Android installiert ein Update nur über die alte Version, wenn beide mit
demselben Schlüssel signiert sind.

- Schlüssel: `~/deckfux-release.jks` (Alias `deckfux`)
- Passwort und Pfad: `android/key.properties` (steht nicht im Git)

Beides sichern, etwa im Passwortmanager und auf einem USB-Stick. Geht eins
davon verloren, müssen alle die App löschen und neu installieren, und ihre
Daten sind weg (außer sie haben vorher eine Sicherung gemacht).

Fingerabdruck des Zertifikats (SHA-256):
`bb:c4:6e:1c:92:84:22:43:f6:14:f9:16:50:bc:4e:9b:cc:db:af:07:15:68:71:c1:09:3f:31:03:20:39:54:ab`

## Jedes Mal

1. Version erhöhen, an zwei Stellen gleich:
   `version: 1.0.13+71` in `pubspec.yaml` (die Zahl nach `+` immer um eins
   höher) und `appVersion = '1.0.13'` in `lib/core/app_theme.dart`.
2. Testen und bauen:

       flutter test
       flutter build apk --release --target-platform android-arm64

   Die APK liegt dann unter `build/app/outputs/flutter-apk/app-release.apk`.
   Umbenennen in `Deckfux-1.0.13-android.apk`.
3. Prüfen, dass sie mit dem eigenen Schlüssel signiert ist (nicht mit dem
   Debug-Schlüssel):

       export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
       ~/Library/Android/sdk/build-tools/36.1.0/apksigner verify --print-certs Deckfux-1.0.13-android.apk

   Dort muss `CN=Deckfux, O=StoveCode` stehen. (Die erste Zeile braucht es,
   weil auf dem Mac kein eigenes Java installiert ist.)
4. Commit und Push auf `main`.
5. Auf GitHub: Releases, „Draft a new release“, neuer Tag `v1.0.13` auf
   `main`, Titel `Deckfux 1.0.13`, darunter kurz, was neu ist. Die APK als
   Datei anhängen. Nicht als „pre-release“ markieren, sonst sieht die App es
   nicht. „Publish release“.

Ab dann meldet die App auf allen Handys mit älterer Version innerhalb eines
Tages das Update.
