# Ein Release machen

Deckfux gibt es in drei Fassungen. Welche entsteht, legt der Bau fest
(`lib/core/edition.dart`):

| Fassung | Bau | Unterschied |
| --- | --- | --- |
| GitHub (APK) | ohne Angabe | wie bisher: fragt einmal am Tag bei GitHub nach einer neuen Version, zeigt den Link zu Ko-fi |
| Play Store | `--dart-define=FASSUNG=play` | keine eigene Update-Frage, kein Ko-fi, Cardmarket nur im Reiter |
| App Store | `--dart-define=FASSUNG=appstore` | keine eigene Update-Frage, kein Ko-fi, Cardmarket nur im Reiter, nennt keine andere Plattform |

„Cardmarket nur im Reiter“ heißt zweierlei (seit 1.36.1). Die App öffnet in
den Stores keine Seiten von Cardmarket von sich aus: Die unsichtbare Abfrage
der Yu-Gi-Oh-Seltenheiten (`RarityProbe`) gibt es nur in der Fassung von
GitHub, weil keine Erlaubnis von Cardmarket vorliegt (Apple, Regel 5.2.2). Die
Seltenheit einer Version lernt die App dort, wenn man sie im Reiter selbst
öffnet oder im Kartenblatt unter „Cardmarket-Version“ zuordnet. Und der Reiter
bleibt bei Cardmarket: Führt ein Link im Hauptfenster woandershin, öffnet ihn
der Browser des Geräts (`CardmarketUrls.opensOutside`). Erlaubt sind
`cardmarket.com` und `paypal.com` samt Unterseiten; eingebettete Rahmen
bleiben. So trifft bei Apples Altersfreigabe „Unrestricted Web Access“ nicht
zu. Ungeprüft, weil dafür ein Kauf nötig wäre: das Bezahlen im Reiter. Leitet
Cardmarket für einen anderen Zahlungsweg auf eine fremde Seite weiter, landet
sie im Browser des Geräts; dann die Domain in `CardmarketUrls.tabDomains`
ergänzen.

Ein Tippfehler bei `FASSUNG` oder eine Store-Fassung auf dem falschen System
startet nicht, damit so ein Bau nicht versehentlich in einen Store geht. Welche Fassung läuft, zeigt die App unter Einstellungen, Über
Deckfux, Datenverkehr im Abschnitt „Updates“: Dort steht der Store oder
`api.github.com`.

In allen Fassungen gleich: Datenschutzerklärung und Lizenzen unter Über
Deckfux, kein Link zum Code.

## Wo was liegt

- Code: `StoveCode/Deckfux_OpenTCG` (soll privat werden).
- Öffentlich, `StoveCode/DeckFux`: alles, was die App von Deckfux selbst lädt.
  Dort liegen die Datenschutzerklärung (`PRIVACY.md`, in der App und in beiden
  Stores verlinkt), das Release `kartenhashes` und die Releases mit der APK.
  Die Fassung von GitHub sieht einmal am Tag unter
  `https://api.github.com/repos/StoveCode/DeckFux/releases/latest` nach.
- Ändert sich `PRIVACY.md` hier, gehört dieselbe Datei auch in
  `StoveCode/DeckFux`.

Versionen bis 1.35.1 fragen noch im Code-Repository nach Updates und nach den
Kartenhashes. Solange es öffentlich ist, erscheint ein Release der Fassung von
GitHub deshalb an beiden Orten. Ist es privat, erfahren diese alten Versionen
von keinem Update mehr.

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
2. Testen: `flutter test`
3. Bauen und veröffentlichen, je Fassung siehe unten.
4. Commit und Push auf `main`.

Vor jedem Bau gilt: Wer `build/` löscht, löscht auch `.dart_tool/flutter_build`
(oder nimmt `flutter clean`), sonst fehlt SQLite im Paket und die App startet
nicht. `zsh tool/release_check.sh <APK oder AAB> <Runner.app>` prüft das fertige
Paket.

## Fassung von GitHub (APK)

    flutter build apk --release --target-platform android-arm64

Die APK liegt dann unter `build/app/outputs/flutter-apk/app-release.apk`.
Umbenennen in `Deckfux-1.0.13-android.apk`.

Prüfen, dass sie mit dem eigenen Schlüssel signiert ist (nicht mit dem
Debug-Schlüssel):

    export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
    ~/Library/Android/sdk/build-tools/36.1.0/apksigner verify --print-certs Deckfux-1.0.13-android.apk

Dort muss `CN=Deckfux, O=StoveCode` stehen. (Die erste Zeile braucht es,
weil auf dem Mac kein eigenes Java installiert ist.)

Auf GitHub in `StoveCode/DeckFux`: Releases, „Draft a new release“, neuer Tag
`v1.0.13` auf `main`, Titel `Deckfux 1.0.13`, darunter kurz, was neu ist. Die
APK als Datei anhängen. Nicht als „pre-release“ markieren, sonst sieht die App
es nicht. „Publish release“.

Ab dann meldet die App auf allen Handys mit älterer Version innerhalb eines
Tages das Update.

## Fassung für den Play Store (App-Bundle)

    flutter build appbundle --release --dart-define=FASSUNG=play

Das Bundle liegt unter `build/app/outputs/bundle/release/app-release.aab` und
wird in der Play Console hochgeladen. Es ist mit dem Schlüssel oben signiert;
für Google ist das der Upload-Schlüssel.

Einmalig beim Anlegen der App in der Play Console: Google signiert die
ausgelieferte App selbst und erzeugt dafür ohne weiteres Zutun einen eigenen
Schlüssel. Dann lässt sich die Fassung aus dem Play Store nicht über eine
installierte APK von GitHub installieren; Android verlangt erst das Entfernen
der alten App. Wer das vermeiden will, übergibt Google bei „Play App Signing“ den
eigenen Schlüssel („Use Play App Signing“, Play Console Help).

Für die Formulare der Play Console: Datenschutz-Adresse siehe oben; im
Formular zur Datensicherheit steht, was Googles Texterkennung (ML Kit) sendet
(siehe `PRIVACY.md`).

Speicherseiten von 16 KB (Pflicht ab Android 15 als Ziel): Am Bundle von
1.36.1 geprüft mit Googles `bundletool` 1.18.1, das Gradle schon mitbringt
(`~/.gradle/caches/modules-2/files-2.1/com.android.tools.build/bundletool`):
`dump config` nennt `"alignment": "PAGE_ALIGNMENT_16K"`, und alle
64-Bit-Bibliotheken sind auf mindestens 16 KB ausgerichtet. Nach einem Wechsel
des Android-Gradle-Plugins oder eines Pakets mit eigener Bibliothek neu prüfen.

Berechtigungen im fertigen Bundle (1.36.2, gelesen mit `bundletool dump
manifest`): Internet, Netzstatus, Kamera, Mitteilungen, Vibration, Start nach
dem Hochfahren und Wachhalten (beide aus WorkManager für den Preisalarm im
Hintergrund), Speicher lesen und bis Android 9 schreiben (aus dem
Kamera-Paket).

Kein Vordergrunddienst (seit 1.36.2): Das Paket `workmanager` trägt
`FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_SHORT_SERVICE` und die Dienstart
`shortService` immer ein, WorkManager selbst `FOREGROUND_SERVICE`. Die App
startet keinen Vordergrunddienst: Der Preisalarm ist eine gewöhnliche
wiederkehrende Aufgabe ohne `expedited` und ohne `foregroundServiceConfig`.
Weil die Play Console zu jeder Art von Vordergrunddienst eine Erklärung
verlangt (Play Console Help, „Understanding foreground service and full-screen
intent requirements“), nimmt `android/app/src/main/AndroidManifest.xml` die
drei Einträge heraus; `test/app_info_test.dart` wacht darüber, dass keine
Aufgabe einen Vordergrunddienst verlangt.

## Fassung für den App Store

    flutter build ipa --release --dart-define=FASSUNG=appstore

Braucht das Entwicklerkonto bei Apple und dessen Signatur in Xcode. Das Paket
liegt unter `build/ios/ipa/` und geht über Xcode oder Transporter zu App Store
Connect. Im Projekt schon eingetragen: `ITSAppUsesNonExemptEncryption` (die
App verschlüsselt nur über das System) und `ios/Runner/PrivacyInfo.xcprivacy`.
Deckfux selbst erhebt nichts. Die Datei nennt trotzdem sechs Datenarten: Es
sind die von Googles Texterkennung, übernommen aus Googles eigenen Dateien in
`ios/Pods/MLKitCommon` und `ios/Pods/MLKitTextRecognitionCommon` (Kennung je
Installation, Nutzung, Leistungswerte, andere Diagnosedaten, „Other User
Content“, „Other Data Types“; nicht mit der Person verknüpft, kein Tracking).
Googles Dateien selbst kommen nicht ins Paket der App, weil ML Kit fest
eingebunden wird (am Release-Bau von 1.36.0 geprüft). Nach einem Wechsel der
ML-Kit-Version neu abgleichen; `test/edition_test.dart` vergleicht, solange
`ios/Pods` da ist. In App Store Connect gehören die Datenschutz-Adresse und
bei „App Privacy“ dieselben sechs Arten dazu.

Die App ist nur für das iPhone gebaut (`TARGETED_DEVICE_FAMILY = 1`). Das
iPad lässt sich später ergänzen; zurücknehmen lässt es sich nicht mehr, sobald
eine Version mit iPad im Store war. Auf einem iPad läuft die App in der
iPhone-Ansicht.

Noch nie hochgeladen, deshalb ungeprüft: Apple sucht nach dem Upload im Paket
nach Systemfunktionen, für die ein Berechtigungstext in `Info.plist` fehlt
(Meldung ITMS-90683 per E-Mail). Zwei Pakete enthalten solche Stellen, ohne
dass Deckfux sie nutzt: die Dateiauswahl (Fotomediathek,
`NSPhotoLibraryUsageDescription`) und die Kamera (Mikrofon,
`NSMicrophoneUsageDescription`; die App öffnet jede Kamera ohne Ton). Kommt
die Meldung, den genannten Schlüssel mit einem Satz in `Info.plist` und
`de.lproj`/`en.lproj` ergänzen und neu bauen; `test/app_info_test.dart` hält
bisher fest, dass der Mikrofon-Schlüssel fehlt.

Das eigene iPhone bekommt die App weiter ohne Angabe gebaut; das ist dann die
Fassung von GitHub ohne Update-Frage.

## Kartenhashes und Lizenzen

- Die Dateien `kartenhashes_yugioh.bin` und `kartenhashes_magic.bin` erzeugt
  `tool/kartenhashes_test.dart`. Sie hängen am Release `kartenhashes` in
  `StoveCode/DeckFux` (als „pre-release“, damit es nie als neueste Version
  gilt). Solange das Code-Repository öffentlich ist, dort am gleichnamigen
  Release dieselben Dateien ersetzen, für Versionen bis 1.35.1.
- Die Seite „Lizenzen“ nimmt Flutter und die Pakete beim Bau selbst auf. Dazu
  kommen die Schrift (`assets/fonts/OFL.txt`) und die Hinweise von Googles
  Texterkennung. Nach einem Wechsel der ML-Kit-Version die Kopie erneuern:

      gzip -9 -n -c ios/Pods/MLKitCommon/NOTICES > assets/licenses/mlkit_notices.txt.gz
