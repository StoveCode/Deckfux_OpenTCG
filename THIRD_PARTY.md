# Fremde Inhalte und Lizenzen / Third-party content and licenses

Der Code von Deckfux steht unter der PolyForm Noncommercial License 1.0.0
(`LICENSE`, dazu `NOTICE` und `TRADEMARKS.md`); Versionen bis 1.1.0 unter der
Apache License 2.0, ab 1.1.1 bis zum Wechsel unter der Apache License 2.0 mit
Commons Clause. Die folgenden Inhalte gehören nicht dazu und behalten ihre
eigenen Bedingungen.
The Deckfux code is licensed under the PolyForm Noncommercial License 1.0.0
(`LICENSE`, see also `NOTICE` and `TRADEMARKS.md`); versions up to 1.1.0 under
the Apache License 2.0, from 1.1.1 until the switch under the Apache License
2.0 with the Commons Clause. The content below is not covered by it and keeps its
own terms.

## Daten zur Laufzeit / Data at runtime

Deckfux enthält keine Kartendaten. Es lädt sie beim Benutzen von diesen
Quellen und hält sich an deren Bedingungen:

- **Scryfall** (https://scryfall.com/docs/api): Magic-Karten, Bilder, Formate,
  Game Changer. Keine Bezahlschranke, kein bloßes Weiterreichen der Daten,
  Künstler und Copyright auf Bildern bleiben sichtbar, kein Anschein einer
  Unterstützung durch Scryfall, Abstand zwischen Abrufen (die App wartet
  mindestens 510 ms je Abruf).
- **YGOPRODeck** (https://ygoprodeck.com/api-guide/): Yu-Gi-Oh-Karten, Bilder,
  Liste der verbotenen und limitierten Karten, Kartentexte. Höchstens 20
  Abrufe pro Sekunde (die App wartet 120 ms je Abruf), Daten und Bilder einmal
  laden und auf dem Gerät behalten (die App speichert jedes Bild).
- **yaml-yugi** von DawnbrandBots (https://github.com/DawnbrandBots/yaml-yugi),
  AGPL-3.0: deutsche Yu-Gi-Oh-Namen, Drucke und Seltenheiten.
- **Cardmarket** (https://www.cardmarket.com): öffentliche Dateien mit
  Preisen und Produktkatalog, eingebettete Webseite. Es gelten die
  Nutzungsbedingungen von Cardmarket.
- **Commander Spellbook** (https://commanderspellbook.com), Code unter MIT:
  Combos, Massen-Landzerstörung und Extrazüge für die EDH-Brackets.
- **Wizards of the Coast**: Regeln der Commander Brackets, in eigenen Worten
  zusammengefasst.

## Marken / Trademarks

Kartennamen, Kartentexte und Kartenbilder: © Wizards of the Coast (Magic: The
Gathering) und © Konami (Yu-Gi-Oh!). Deckfux ist inoffizielle Fan-Software und
weder von Wizards of the Coast noch von Konami, Cardmarket, Scryfall,
YGOPRODeck oder Commander Spellbook genehmigt oder unterstützt.

## In der App enthalten / Bundled

- Schrift **Zilla Slab**, SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).
- **Google ML Kit** Texterkennung (über das Flutter-Paket
  `google_mlkit_text_recognition`), es gelten die ML-Kit-Bedingungen von Google.
- Flutter-Pakete laut `pubspec.yaml`, jeweils unter ihrer eigenen Lizenz.
  Für den Preisalarm: `workmanager` (MIT) für die Prüfung im Hintergrund,
  `flutter_local_notifications` (BSD-3-Clause) für die Mitteilung, darüber
  `timezone` (BSD-2-Clause). Unter Android dazu `desugar_jdk_libs` von Google
  (GPL-2.0 mit Classpath Exception), das neuere Java-Bibliotheken auf älteren
  Android-Fassungen bereitstellt.
- **camera_avfoundation** 0.10.3 von den Flutter-Autoren (BSD-3-Clause), als
  Kopie in `third_party/camera_avfoundation` mit einer kleinen Änderung für
  Fotos in voller Auflösung (`DECKFUX.md` dort). A copy of the iOS camera
  package with a small change for full-resolution photos.

## Scan-Turm / Scan tower

`assets/downloads/scanturm_v3.zip` (STL, OpenSCAD, Anleitung) ist ein eigener
Entwurf. Nur das Prinzip ähnelt dem *Card Slinger 3.0*; dessen Modell steht
laut Modellseite unter CC BY-NC-ND, der Autor gibt „patent pending“ an.
Die Dateien des Scan-Turms stehen unter **CC BY-NC-SA 4.0**
(https://creativecommons.org/licenses/by-nc-sa/4.0/): **nur private, nicht
kommerzielle Nutzung.**
