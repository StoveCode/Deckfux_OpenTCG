# Android und iOS

Fast alles ist Dart. Nativer Code steht nur dort, wo ein Flutter-Plugin fehlt oder zu langsam ist. Er liegt in zwei Dateien: [`MainActivity.kt`](https://github.com/StoveCode/Deckfux_OpenTCG/blob/main/android/app/src/main/kotlin/com/stovecode/tcg_collector/MainActivity.kt) für Android und [`AppDelegate.swift`](https://github.com/StoveCode/Deckfux_OpenTCG/blob/main/ios/Runner/AppDelegate.swift) für iOS. Dazu kommt eine angepasste Kopie des iOS-Kamera-Plugins.

## Die Kanäle

Dart und der native Code sprechen über vier `MethodChannel`. Die Namen der Kanäle und Methoden sind deutsch und auf beiden Systemen gleich.

| Kanal | Dart-Seite | Methoden | Wozu |
| --- | --- | --- | --- |
| `tcg_collector/lesen` | [`text_recognition_service.dart`](../referenz/code/scan.md#text-recognition-service-dart) | `lesen`, `schliessen` | Texterkennung mit ML Kit ohne den Umweg über das Plugin. |
| `tcg_collector/wach` | [`keep_awake.dart`](../referenz/code/core.md#keep-awake-dart) | `set`, `wach`, `sparmodus`, `thermal`, `kamera`, `nahfokus`, `linse`, `einstellungen` | Bildschirm wachhalten, Zustand des Geräts, Kennwerte und Fokus der Kamera. |
| `tcg_collector/datei` | [`incoming_file.dart`](../referenz/code/share.md#incoming-file-dart) | Pfade eingehender Dateien | Geteilte Sammlungen, die jemand von außen mit Deckfux öffnet. |
| `deckfux/camera_photo` | [`full_photo.dart`](../referenz/code/scan.md#full-photo-dart) | `setFullResolution`, `largestPhotoSize` | Fotos in voller Sensorauflösung, nur iOS. |

### Texterkennung direkt

Der Scan ruft ML Kit über den eigenen Kanal auf statt über das Plugin `google_mlkit_text_recognition`. Der Kommentar in `text_recognition_service.dart` nennt die Gründe: Das Plugin schickt unter Android jedes einzelne Zeichen mit und führt alle Aufrufe auf einem Thread aus. Unter iOS rechnet es jedes Bild vor dem Lesen auf dem Haupt-Thread der App um. Der eigene Weg arbeitet mit zwei Erkennern gleichzeitig (einer für das ganze Bild, einer für den vergrößerten Ausschnitt) und gibt nur Zeilen zurück. Auch das Foto der Seite „Druckcode nah fotografieren“ geht am iPhone seit 1.35.1 direkt über den Kanal (Format `rgba`), statt als neu gespeicherte PNG-Datei über das Plugin.

Fehlt der Kanal oder scheitert ein Aufruf, gilt für den Rest der Sitzung wieder das Plugin. Es bleibt deshalb als Abhängigkeit im Projekt. Unter Android ist ML Kit zusätzlich direkt eingebunden (`com.google.mlkit:text-recognition:16.0.1` in `android/app/build.gradle.kts`, in derselben Version wie im Plugin).

### Wachhalten und Gerätezustand

`KeepAwake` zählt, wie viele Stellen den Bildschirm gerade anhalten, und setzt den Schalter des Geräts alle acht Sekunden neu, solange mindestens eine hält (`watchEvery`). Der Abstand ist bewusst kürzer als die kürzeste Sperrzeit eines iPhones, damit ein verlorener Schalter wieder steht, bevor der Bildschirm dunkel wird. `DeviceState` liefert über denselben Kanal die Wärmestufe des Geräts (0 normal bis 3 kritisch), den Stromsparmodus und die Kennwerte der Kamera, aus denen der Scan seinen Zoom plant ([Kamera, Tempo und Akku](../scan/kamera.md)).

Zwei Methoden wirken nur auf dem iPhone: `nahfokus` beschränkt den Autofokus auf den Nahbereich, `linse` stellt von Hand scharf. Android antwortet darauf fest mit „nicht unterstützt“. Eine Methode gibt es nur unter Android: `einstellungen` öffnet die Seite der App in den Einstellungen des Geräts (`DeviceState.openAppSettings`). Der Scan bietet sie an, wenn die Kamera verweigert ist; am iPhone führt derselbe Knopf über `url_launcher` dorthin.

### Eingehende Dateien

Wer eine geteilte Sammlung in einer anderen App antippt und Deckfux wählt, landet in `IncomingFiles`. Das Gerät legt eine Kopie der Datei in den Zwischenspeicher der App, und Dart holt den Pfad über den Kanal.

- **Android:** `AndroidManifest.xml` meldet die Haupt-Activity für `VIEW` und `SEND` mit dem Typ `text/html` an.
- **iOS:** `Info.plist` meldet unter `CFBundleDocumentTypes` den Typ `public.html` an.

### Foto in voller Auflösung

Für den Mehrfach-Scan nimmt das iPhone Fotos in der vollen Auflösung des Sensors auf (48 MP beim iPhone 14 Pro). Das Plugin `camera_avfoundation` kann das nicht. Deshalb liegt unter `third_party/camera_avfoundation/` eine Kopie der Version 0.10.3 mit einer kleinen Änderung, eingebunden über `dependency_overrides` in `pubspec.yaml`. Was geändert ist, steht in [`DECKFUX.md`](https://github.com/StoveCode/Deckfux_OpenTCG/blob/main/third_party/camera_avfoundation/DECKFUX.md) in diesem Ordner, die Stellen im Code sind mit `Deckfux` markiert.

!!! warning "Beim Aktualisieren des Kamera-Plugins"
    Eine neue Version von `camera_avfoundation` kommt nicht von selbst an, weil die Überschreibung auf den Ordner zeigt. Wer das Plugin hebt, muss die Kopie ersetzen und die beiden markierten Änderungen erneut einbauen.

## Lauf im Hintergrund

Preisalarme werden auch geprüft, wenn die App geschlossen ist. Android und iOS starten dafür eine eigene, unsichtbare Instanz der App ohne Oberfläche. Ihr Einstieg ist `alertBackgroundMain()` in [`alert_service.dart`](../referenz/code/alerts.md#alert-service-dart).

| | Android | iOS |
| --- | --- | --- |
| Mechanik | WorkManager über das Plugin `workmanager` | `BGTaskScheduler` über dasselbe Plugin |
| Takt | alle 4 Stunden, erster Lauf nach 2 Stunden, nur mit Netz | frühestens nach 2 Stunden, den Zeitpunkt bestimmt iOS |
| Zeitgrenze im Code | 120 Sekunden | 22 Sekunden (iOS beendet die App nach 30) |
| Anmeldung | beim Einschalten des Laufs | `Info.plist` (`UIBackgroundModes: fetch`, `BGTaskSchedulerPermittedIdentifiers`) und `AppDelegate.swift`, vor dem Ende des Starts |

Der Name des Laufs, `com.stovecode.tcgCollector.preisalarm`, muss an drei Stellen gleich lauten: in `alert_service.dart`, in `Info.plist` und in `AppDelegate.swift`. Was der Lauf inhaltlich tut, steht unter [Preisalarme](../funktionen/preisalarme.md#prufung-im-hintergrund).

## Rechte und Kennungen

| | Android | iOS |
| --- | --- | --- |
| Kennung der App | `com.stovecode.tcg_collector` | `com.stovecode.tcgCollector` |
| Rechte | `INTERNET`, `CAMERA` | Kamera (`NSCameraUsageDescription`) |
| Mindestversion | die von Flutter vorgegebene (`flutter.minSdkVersion`) | iOS 15.5 |
| Sprache des nativen Codes | Kotlin, Java 17 | Swift |
| Signatur | `android/key.properties`, sonst der Debug-Schlüssel | über Xcode |

Die Erlaubnis für Mitteilungen erfragt die App erst, wenn der erste Preisalarm angelegt wird (`AlertDevice.ask`).

## Was sich zwischen den Systemen unterscheidet

| Thema | Android | iOS |
| --- | --- | --- |
| Hinweis auf neue Version | ja, einmal täglich über die GitHub-API | nein |
| Foto mit 48 MP | nein | ja |
| Fokus von Hand, Nahfokus | nein | ja |
| Bildformat aus dem Kamerastrom | NV21 mit Drehung | BGRA, aufrecht |
| Zurück im Cardmarket-Reiter | die Zurück-Taste blättert im Browser zurück | Wischen vom linken Rand blättert zurück (`cardmarketPlatformExtras`) |
| Dateifeld einer Cardmarket-Seite | öffnet die Dateiauswahl über `file_picker` (`cardmarketPlatformExtras`) | zeigt die Webansicht von selbst |
| Scharfstellen auf der Seite „Druckcode nah fotografieren“ | durchgehender Autofokus (ein Fokuspunkt hielte die Schärfe nach einer Messung fest) | Fokuspunkt in der Bildmitte |

Die Unterschiede im Bildformat sind in `text_recognition_service.dart` gekapselt. Der Rest des Scans arbeitet mit aufrechten Bildpunkten und merkt davon nichts.
