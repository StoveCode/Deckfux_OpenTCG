# Kamera, Tempo und Akku

Diese Seite beschreibt alles, was die Kamera im Einzelscan selbst betrifft: wie oft gelesen wird, Zoom, Belichtung, Auflösung, und wie sich der Scan beobachten lässt. Die Schalter dazu legt [`ScanPrefs`](../referenz/code/scan.md#scan-prefs-dart) in der Tabelle `meta` ab. Der Scan stellt sie im Feld unter dem Regler-Symbol, die Einstellungen stellen dieselben Einträge unter „Scan“.

## Takt

Die Texterkennung ist das Teuerste am Scan. [`ScanPace`](../referenz/code/scan.md#scan-pace-dart) legt fest, wie oft der Scan ein Kamerabild liest. Bilder dazwischen werden verworfen.

| Lage | Abstand zwischen zwei gelesenen Bildern |
| --- | --- |
| Karte im Rahmen | 60 ms (`normalActive`) |
| seit einer Weile nichts Lesbares im Rahmen | 350 ms (`normalIdle`) |

### Akku sparen

Mit dem Schalter „Akku sparen“ (`scan_akku_sparen`, Vorgabe: aus) liest der Scan eine neue Karte anfangs genauso zügig und danach seltener.

| Lage | Abstand |
| --- | --- |
| die ersten 6 Bilder einer Karte (`saverBurst`) | 60 ms, wie ohne den Schalter |
| danach | 180 ms (`saverActive`), also rund fünfmal je Sekunde |
| die behandelte Karte liegt noch da | 320 ms (`saverLingering`), also rund dreimal je Sekunde |

Die Kamera liefert dann 15 statt 30 Bilder je Sekunde (`saverFps`). Die Abstände liegen knapp unter dem Vielfachen eines Kamerabilds bei 15 Bildern je Sekunde (66,7 ms). Sonst entschiede laut Kommentar das Zittern der Kamera, ob das dritte oder das vierte Bild gelesen wird.

Dazu legt der Scan die Kamera schlafen: Alle 5 Sekunden prüft er, ob seit dem letzten Mal eine Karte kam oder jemand etwas bedient hat (`restCheck`). War neunmal in Folge nichts los (`restAfterChecks`), also nach 45 bis 50 Sekunden, ruht die Kamera, und das Gerät darf sich wieder von selbst sperren. Ein Tippen weckt sie.

## Auflösung

Der Scan startet die Kamera mit `ResolutionPreset.veryHigh` oder, mit dem Schalter „Kamera in 4K“ (`scan_4k`), mit `ultraHigh` bei 15 Bildern je Sekunde. Mehr Bildpunkte lassen sehr kleine Schrift groß genug ankommen, kosten aber Zeit je Bild und Wärme. „Akku sparen“ und 4K schließen sich aus: Sparen gilt. Kann die Kamera 4K nicht, gilt die normale Auflösung.

Der Scan nimmt die hohe Auflösung deshalb von selbst zurück (`_suspendHighRes`):

- wenn das Bild ruckelt (`_watchLoad` misst die Dauer je Bild),
- wenn das Gerät heiß wird: Alle 5 Sekunden fragt er die Wärmestufe ab, ab Stufe 2 schaltet er zurück (`DeviceState.thermal`).

## Auto-Zoom

[`AutoZoom`](../referenz/code/scan.md#auto-zoom-dart) hält die Karte so groß im Bild, dass sie den Rahmen füllt. Der Nutzer muss den Abstand nicht genau treffen.

Gemessen wird am Text der Karte: Die Titelzeile steht bei 7 % der Kartenhöhe, die Fußzeile bei 95 %. Der Abstand der beiden verrät die Größe der Karte (`CardFill`).

`ZoomPlan` legt Ausgang und Grenzen für die jeweilige Kamera fest. Der Gedanke dahinter steht im Kommentar: Füllt die Karte den Rahmen, hängt der Abstand zum Handy nur am Zoom. Bei 1,0-fach sind es mit einer üblichen Hauptkamera rund 10 cm. So nah stellen viele Hauptkameras nicht scharf, das Handy wirft Schatten, und die Schärfe reicht nur über wenige Millimeter. Der Zoom soll deshalb so stehen, dass die Karte den Rahmen aus 20 bis 33 cm füllt.

Die Kennwerte der Kamera kommen vom Gerät ([Android und iOS](../architektur/plattform.md#wachhalten-und-geratezustand)):

| System | Kennwerte | Fabrik |
| --- | --- | --- |
| Android | Brennweite, Größe des Sensors, Naheinstellgrenze | `ZoomPlan.fromCamera` |
| iPhone | Bildwinkel und Naheinstellgrenze der Hauptkamera | `ZoomPlan.fromField` |

Bei einer Kamera aus mehreren Linsen nennt das Gerät als Naheinstellgrenze oft die der Linse, die am nächsten scharfstellt (Ultraweitwinkel für Makro). `ZoomPlan.fromFacts` wählt deshalb die Angaben der Hauptlinse. Fehlen brauchbare Werte, gelten die einer üblichen Hauptkamera.

Wer den Zoom-Regler von Hand bewegt, schaltet den Auto-Zoom damit aus.

## Schärfe

Der Autofokus der Kamera arbeitet durchgehend. Der Scan stößt ihn nicht bei jeder Karte neu an. Der Kommentar in `_process` nennt den Grund: Bis Version 0.9.8 stellte die App bei jeder Karte neu scharf, das ließ das Bild pumpen.

Ein Tippen ins Bild stellt auf diese Stelle scharf (`FocusMarker` zeigt sie). Auf dem iPhone lässt sich der Autofokus auf den Nahbereich beschränken und die Linse von Hand stellen.

## Automatische Helligkeit

Die Kamera belichtet auf das ganze Bild. Liegt die Karte auf hellem oder dunklem Grund oder spiegelt ihre Folie, wird die kleine Schrift zu hell oder zu dunkel. [`AutoExposure`](../referenz/code/scan.md#auto-exposure-dart) misst deshalb die Karte im Rahmen (`FrameLight`) und stellt die Belichtungskorrektur der Kamera nach.

Spiegelung hat Vorrang. Der Kommentar begründet das: Ausgefressene Stellen tragen keine Schrift mehr, ein etwas zu dunkles Bild liest die Texterkennung dagegen noch gut.

## Bildstrom unter Android

Unter Android ruht der Bildstrom, wenn der Scan gerade keine Bilder braucht: im Leerlauf zwischen zwei Blicken und solange eine Rückfrage offen ist (`_holdStream`, `_parkStream`). Der Kommentar nennt den Grund: Das Kamera-Plugin reicht dort jedes Bild mit rund 7 MB über den Haupt-Thread der App nach Dart, 30-mal je Sekunde, ob der Scan es liest oder nicht. Das füllt laufend den Speicher.

Liegt eine Karte im Rahmen, läuft der Strom durch, damit das nächste Bild sofort da ist. Unter iOS kopiert das Plugin im Hintergrund, dort bleibt der Strom immer an.

Als Sicherung prüft `_watchStream` alle zwei Sekunden, ob Bilder kommen, wenn welche kommen sollten, und stößt den Strom sonst neu an.

## Was der Scan anzeigt

- **Rahmen.** `FrameMapper.frameInView` legt den Kartenrahmen mittig in die Vorschau, im Kartenformat. Oben und unten bleiben mindestens 52 Punkte frei für Knöpfe und Hinweis.
- **Status.** `CameraStatus` zeigt neben dem Zahnrad, was gerade gilt: Zoom, Fokus, Lesbarkeit, 4K und eine geänderte Helligkeit.
- **Hinweise.** Unter dem Rahmen steht, was der Scan gerade tut oder braucht, zum Beispiel dass die Karte zu nah liegt (`_aimHint`).
- **Der Scan ist immer dunkel**, unabhängig vom Aussehen der übrigen App (`README.de.md`, Abschnitt „Aussehen, Name und Symbol“).

## Scan-Protokoll

[`ScanLog`](../referenz/code/scan.md#scan-log-dart) hält die letzten Scans fest: was gelesen wurde, wie lange Lesen und Nachschlagen gedauert haben und welchen Weg die Zuordnung nahm (`ScanResult.steps`). Damit lässt sich nachvollziehen, warum ein Scan langsam oder falsch war.

Das Protokoll liegt nur im Arbeitsspeicher und verlässt das Gerät nicht von selbst. Es steht in den Einstellungen unter „Scan“.

Für Messungen am Gerät gibt es zusätzlich den Bau mit `SCAN_DIAG` ([Abstimmen](abstimmen.md#diagnose)) und eigene Integrationstests für Tempo und Licht ([Tests](../entwicklung/tests.md#integrationstests)).
