# Release

Eine Version erscheint als Release auf GitHub mit der APK für Android als Anhang. Die App prüft auf Android höchstens einmal am Tag, ob es eine neuere gibt (`UpdateCheck`, [Einstellungen](../funktionen/einstellungen.md)). Einen Bau-Server gibt es nicht: Gebaut, geprüft und veröffentlicht wird von Hand.

## Ablauf im Überblick

```mermaid
flowchart TB
    A["Version erhöhen<br/>pubspec.yaml und appVersion"] --> B["flutter analyze<br/>flutter test"]
    B --> C["flutter build apk --release"]
    C --> D["Signatur prüfen<br/>apksigner verify"]
    D --> E["tool/release_check.sh<br/>Bibliotheken im Paket?"]
    E --> F["Empfehlung: APK einmal starten"]
    F --> G["Commit und Push auf main"]
    G --> H["GitHub-Release mit Tag vX.Y.Z,<br/>APK anhängen"]
    H --> I["App meldet das Update<br/>innerhalb eines Tages"]
```

## Prüfung des fertigen Pakets

`tool/release_check.sh` prüft einen Release-Bau, bevor er veröffentlicht wird: Liegen die Bibliotheken im Paket, ohne die die App nicht startet?

```bash
zsh tool/release_check.sh <Deckfux.apk> <Runner.app>
```

Hintergrund ist die Version 1.29.7, die nicht startete. SQLite und `objective_c` kommen über Bau-Skripte der Pakete ins Paket der App. Fehlt der Ordner `build/`, hält Flutter sie anhand von `.dart_tool/flutter_build` für fertig und packt sie nicht neu ein. `flutter test` bemerkt das nicht, weil die Tests nicht das fertige Paket starten.

Das Skript ist in `RELEASING.md` nicht erwähnt. Es gehört zwischen das Prüfen der Signatur und den Push. Aus demselben Grund empfiehlt diese Dokumentation, die fertige APK vor dem Veröffentlichen einmal auf einem Gerät oder im Emulator zu starten. Das ist eine Empfehlung dieser Seite, keine Regel aus dem Repository.

## Worauf es ankommt

| Punkt | Warum |
| --- | --- |
| Version an beiden Stellen gleich | `test/app_info_test.dart` schlägt sonst fehl. Die App vergleicht `appVersion` mit dem Tag des Release. |
| Zahl nach dem `+` erhöhen | Flutter setzt daraus den `versionCode` von Android. Android nimmt eine APK nur als Update an, wenn er höher ist. |
| Derselbe Schlüssel | Android installiert ein Update nur, wenn beide Fassungen gleich signiert sind. |
| Tag `vX.Y.Z` | `UpdateCheck` liest die Version aus dem Tag und vergleicht Zahl für Zahl (`compareVersions`). |
| Nicht als „pre-release“ markieren | Die Abfrage `releases/latest` liefert solche Releases nicht. |
| APK als Anhang | Die App bietet die angehängte APK an. |

## Die Anleitung im Repository

Der folgende Abschnitt ist die Datei `RELEASING.md` aus dem Repository, unverändert eingebunden. Sie ist die maßgebliche Anleitung. Pfade und Befehle darin gelten für den Rechner, auf dem die Releases entstehen.

--8<-- "RELEASING.md:2"

## iOS

Die Anleitung oben beschreibt Android. Für das iPhone gibt es im Repository keinen beschriebenen Weg zur Veröffentlichung. Die Update-Prüfung ist dort ganz aus (`UpdateCheck.supported`).

## Bild-Hashes

Die Bild-Hashes der Kartenmotive liegen als eigenes Release mit dem Tag `kartenhashes` im Repository und werden unabhängig von App-Versionen erneuert ([Bauen](bauen.md#bild-hashes-erzeugen)).
