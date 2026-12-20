# Entscheidungen

Diese Seite hält die Grundsatzentscheidungen fest, die den Code prägen. Zu jeder steht, was entschieden ist, womit es begründet wird und was daraus folgt. Die Begründungen stammen aus Kommentaren im Code und aus den Dateien im Repository. Wo dort kein Grund steht, ist das vermerkt.

## 1. Kein eigener Server

**Entscheidung.** Die App hat kein Konto, keinen eigenen Server und keine Analyse. Alles liegt auf dem Gerät, Daten kommen direkt von öffentlichen Quellen.

**Beleg.** `README.de.md` („Ohne Konto, ohne Werbung, ohne Abo, ohne eigenen Server“), `PRIVACY.md`.

**Folgen.**

- Es gibt keinen Abgleich zwischen Geräten. Der Weg von Gerät zu Gerät ist die [Sicherung](../daten/sicherung.md) als Datei.
- Preisalarme prüft das Gerät selbst in einem kurzen [Hintergrundlauf](plattform.md#lauf-im-hintergrund), Mitteilungen sind lokale Mitteilungen.
- Geteilte Sammlungen sind eigenständige Dateien, die auch ohne die App lesbar sind ([Teilen](../funktionen/teilen.md)).
- Neue Versionen für Android kommen als Release bei GitHub, die App sieht dort einmal täglich nach.
- Die App muss sich gegenüber fremden Servern selbst zügeln ([Netz und Abruflimits](../daten/netz.md)).

## 2. SQLite direkt, ohne Abbildungsschicht

**Entscheidung.** Die App verwendet das Paket `sqlite3` und schreibt SQL von Hand. Es gibt kein ORM und keinen erzeugten Code.

**Beleg.** `pubspec.yaml`, [`app_db.dart`](../referenz/code/data.md#app-db-dart). Ein Grund für die Wahl gegen eine Abbildungsschicht ist im Code nicht festgehalten.

**Folgen.**

- Die Zugriffe sind synchron. Kurze Abfragen laufen direkt im Haupt-Isolate, langes Einlesen in einem eigenen Isolate mit eigener Verbindung.
- Das Schema steht als ein SQL-Text im Code, und Änderungen sind eine Liste von `ALTER TABLE`-Befehlen ([Datenbank](../daten/datenbank.md#schema-und-anderungen)).
- Die native SQLite-Bibliothek muss in jeder gebauten App enthalten sein. Fehlt sie, startet die App nicht. Deshalb prüft `tool/release_check.sh` jede fertige App darauf ([Veröffentlichung](../entwicklung/release.md)).

## 3. Zustand ohne Zusatzpaket

**Entscheidung.** `ChangeNotifier`, `ListenableBuilder` und Übergabe im Konstruktor. Kein Provider, Riverpod, Bloc oder Service-Locator.

**Beleg.** [`main.dart`](../referenz/code/lib.md#main-dart), `pubspec.yaml`. Ein Grund ist im Code nicht festgehalten.

**Folgen.** Siehe [Zustand und Dienste](zustand.md). Die Zahl der Pakete bleibt klein ([Pakete](../referenz/pakete.md)).

## 4. Texterkennung auf dem Gerät, hinter einer einzigen Klasse

**Entscheidung.** Gelesen wird mit Google ML Kit auf dem Gerät, ohne Netz. `TextRecognitionService` ist die einzige Stelle, die ML Kit kennt.

**Beleg.** Kommentar an der Klasse in [`text_recognition_service.dart`](../referenz/code/scan.md#text-recognition-service-dart): „Läuft auf dem Gerät, ohne Netz und ohne Kosten. Diese Klasse ist die einzige Stelle, die ML Kit kennt: Für die spätere Web-Variante wird nur sie ersetzt.“

**Folgen.** Der Rest des Scans arbeitet nur mit Textzeilen und ihren Rechtecken (`RawLine`). Wer die Erkennung tauschen will, tauscht diese eine Klasse.

## 5. Übernommen wird nur, was belegt ist

**Entscheidung.** Der Scan übernimmt eine Karte nur dann ohne Rückfrage, wenn zwei voneinander unabhängige Belege auf genau eine Version zeigen. In allen anderen Fällen zeigt er eine Auswahl oder fragt nach.

**Beleg.** `README.de.md`, Abschnitt „Wann der Scan ohne Rückfrage übernimmt“, umgesetzt in `ArtDecision`, `ScanResolve` und den Resolvern.

**Folgen.** Siehe [Wann ein Ergebnis sicher ist](../scan/sicher.md). Ein Treffer, der nur aus dem Bild-Hash stammt, gilt immer als Frage und nie als sicher.

## 6. Der Name kommt aus den Daten, nicht aus dem Bild

**Entscheidung.** Was die Kamera liest, dient nur zum Finden. Angezeigt und gespeichert wird der Name aus dem Datensatz der Karte.

**Beleg.** [`models.dart`](../referenz/code/data.md#models-dart) und die Resolver: Das Ergebnis eines Scans ist ein `CardCandidate` aus der Datenbank.

**Folgen.** Ein Lesefehler der Kamera kann nicht als Kartenname in der Bibliothek landen. Die Sprache der Karte und beide Namen (deutsch und englisch) kommen ebenfalls aus den Daten.

## 7. Texte der Oberfläche stehen im Code

**Entscheidung.** Jeder Text steht dort, wo er gebraucht wird, in beiden Sprachen: `tr('Abbrechen', 'Cancel')`. Es gibt keine ARB-Dateien und keinen erzeugten Code für Übersetzungen.

**Beleg.** [`language.dart`](../referenz/code/core.md#language-dart): „Gilt für alles, was die App zeigt, auch Meldungen aus Diensten ohne BuildContext.“

**Folgen.** Texte funktionieren auch in Diensten und Isolates. Dass kein Text einsprachig bleibt, sichert das Prüfprogramm `tool/l10n_check.py` ([Texte und Sprache](../entwicklung/sprache.md)).

## 8. Schwere Arbeit in eigenen Isolates

**Entscheidung.** Das Einlesen großer Dateien und rechenintensive Bildverarbeitung laufen nicht im Haupt-Isolate.

**Beleg.** `runInIsolate` in [`app_db.dart`](../referenz/code/data.md#app-db-dart): „Jeder Isolate öffnet seine eigene Verbindung über den Pfad; Verbindungen werden nie weitergereicht.“

**Folgen.** Funktionen, die im Isolate laufen, sind Funktionen auf oberster Ebene und bekommen den Pfad der Datenbank statt eines `AppDb`. Die Datenbank läuft im WAL-Modus, damit die Oberfläche lesen kann, während ein Isolate schreibt.

## 9. Eigene Kopie des iOS-Kamera-Plugins

**Entscheidung.** `camera_avfoundation` liegt als angepasste Kopie im Repository.

**Beleg.** `third_party/camera_avfoundation/DECKFUX.md`: Das Original nimmt keine Fotos in voller Sensorauflösung auf.

**Folgen.** Siehe [Android und iOS](plattform.md#foto-in-voller-auflosung). Die Kopie muss beim Heben des Plugins von Hand nachgezogen werden.

## 10. Kennungen und Paketname bleiben

**Entscheidung.** Die App heißt „Deckfux“, aber das Dart-Paket heißt weiter `tcg_collector`, die Datenbank `tcg_collector.sqlite` und die Kennungen `com.stovecode.tcg_collector` (Android) und `com.stovecode.tcgCollector` (iOS).

**Beleg.** `README.de.md`, Abschnitt „Aussehen, Name und Symbol“: Die Kennungen „bleiben, sonst gingen die Daten auf dem Gerät verloren“.

**Folgen.** Der sichtbare Name steht an drei Stellen: `appName` in `lib/core/app_theme.dart`, `android:label` in `AndroidManifest.xml` und `CFBundleDisplayName` in `Info.plist`.

## 11. Kommentare auf Deutsch, Bezeichner auf Englisch

**Entscheidung.** Klassen, Funktionen und Variablen tragen englische Namen. Kommentare, Namen von Tests, Schlüssel in der Tabelle `meta` und Namen der nativen Kanäle sind überwiegend deutsch.

**Beleg.** Durchgehend im Code, zum Beispiel `scan_akku_sparen`, `tcg_collector/wach`, `test/alles_loeschen_test.dart`. Eine geschriebene Regel dazu gibt es im Repository nicht.

**Folgen.** Siehe [Konventionen](../entwicklung/konventionen.md). Die erzeugte [Code-Referenz](../referenz/code/index.md) übernimmt die Kommentare unverändert und ist deshalb deutsch.

## 12. Nicht-kommerzielle Lizenz

**Entscheidung.** Der Code steht unter PolyForm Noncommercial 1.0.0. Beiträge räumen StoveCode zusätzlich das Recht ein, sie unter anderen Bedingungen zu lizenzieren.

**Beleg.** `LICENSE`, `CONTRIBUTING.md`.

**Folgen.** Die Lizenzen der verwendeten Pakete und Daten stehen in `THIRD_PARTY.md`, Markenhinweise in `TRADEMARKS.md`.
