# Glossar

Begriffe, wie diese Dokumentation und die Kommentare im Code sie verwenden. Wo es einen Namen im Code gibt, steht er dabei.

## Karten und Daten

Karte
:   Die Spielkarte unabhängig vom Druck, zum Beispiel „Lightning Bolt“.

Druck
:   Eine bestimmte Ausgabe einer Karte in einem Set. Bei Magic bestimmt ihn die Sammlernummer im Set, bei Yu-Gi-Oh der Druckcode.

Version
:   Was die App am Ende unterscheidet und bepreist: bei Magic der Druck, bei Yu-Gi-Oh das Cardmarket-Produkt innerhalb eines Drucks. Siehe [Kartendaten](../daten/kartendaten.md).

Druckcode
:   Der Code auf einer Yu-Gi-Oh-Karte, der Set, Sprache und Nummer nennt, etwa `LOB-DE001`. Für den Vergleich wird das Sprachkürzel entfernt.

Kartencode
:   Die achtstellige Nummer unten links auf einer Yu-Gi-Oh-Karte (`passcode`). Sie gehört zur Karte, nicht zum Druck.

Sammlernummer
:   Die Nummer einer Magic-Karte innerhalb ihres Sets. Zusammen mit dem Set-Kürzel bestimmt sie den Druck.

Kennung
:   Sammelbegriff für alles, was auf der Karte einen Druck eingrenzt: Nummer, Set-Kürzel, Jahr, Druckcode, Kartencode. Im Gegensatz zum Titel. Siehe [Lesen](../scan/lesen.md).

Suchname
:   Ein Name in normalisierter Form (`name_norm`), über den die Karte gefunden wird (`text_norm.dart`).

Produkt
:   Ein Eintrag im Katalog von Cardmarket mit eigener Nummer (`idProduct`) und eigenem Preis.

Paket
:   Ein Satz Kartendaten, der sich einzeln laden und löschen lässt, etwa „Magic Englisch“ oder „Yu-Gi-Oh Deutsch“. Siehe [Quellen und Aktualisierung](../daten/quellen.md).

Preisart
:   Welcher Preis von Cardmarket als Preis einer Karte gilt: Trend oder niedrigster Preis (`PriceBasis`). Siehe [Preise](../daten/preise.md).

Trend
:   Der Trendpreis aus der Preisdatei von Cardmarket. Die Vorgabe der Preisart.

## Scan

Sicher
:   Eine Karte gilt als sicher erkannt, wenn zwei unabhängige Belege zu genau einer Version führen (`Confidence`). Siehe [Wann ein Ergebnis sicher ist](../scan/sicher.md).

Beleg
:   Ein gelesenes Merkmal, das für eine Version spricht: Titel, Kennung, Motiv, Kartentext.

Rückfrage
:   Das Blatt, auf dem der Nutzer die Version wählt, wenn der Scan nicht sicher ist (`ResultSheet`).

Bruchstück
:   Ein Teil einer Kennung, der gelesen wurde, aber für sich nicht zählt, etwa ein halber Druckcode. Er verlängert das Warten auf die ganze Kennung.

Motiv
:   Das Bild auf der Karte. Der Scan vergleicht es mit dem Kartenbild der Kandidaten. Siehe [Motiv und Bild-Hash](../scan/motiv.md).

Bild-Hash
:   Eine kurze Kennzahl eines Motivs (`ArtHash`). Ähnliche Motive haben ähnliche Kennzahlen. Die App vergleicht das gelesene Motiv mit vorberechneten Werten, ohne dafür Kartenbilder zu laden.

Stimme
:   Ein Kamerabild, in dem ein Merkmal gelesen wurde. Ein Merkmal zählt erst ab einer Mindestzahl von Stimmen (`ScanAggregator`). Siehe [Abstimmen und Warten](../scan/abstimmen.md).

Scan-Ziel
:   Wohin eine erkannte Karte kommt: Bibliothek, ein Ordner oder ein Deck (`ScanTarget`).

## App und Oberfläche

Reiter
:   Einer der fünf Hauptbereiche am unteren Rand: Scan, Bibliothek, Decks, Handel, Cardmarket. Im Code „Tab“.

Blatt
:   Eine Fläche, die von unten über die Seite fährt (`showModalBottomSheet`), etwa das Kartenblatt.

Bibliothek
:   Der Bestand an Karten, die der Nutzer besitzt (`ScanSession`).

Eintrag
:   Eine Zeile der Bibliothek: eine Version mit Stückzahl und Angaben (`SessionEntry`).

Exemplar
:   Eine einzelne physische Karte. Ein Eintrag mit Stückzahl drei steht für drei Exemplare.

Proxy
:   Ein Platzhalter für eine Karte, die man nicht besitzt. Er hat keinen Wert, lässt sich nicht verkaufen und gilt im Deck als vorhanden.

Zeile
:   Im Deck: eine Karte mit Stückzahl, mit oder ohne festgelegte Version (`DeckLine`).

Bereich
:   Der Teil eines Decks, in dem eine Zeile liegt: Hauptdeck, Sideboard, bei Yu-Gi-Oh Main, Extra und Side Deck (`DeckZone`).

Vormerken
:   Eine Karte für Verkauf oder Einkauf in den Handel legen, ohne dass sich an der Bibliothek etwas ändert.

Station
:   Der Status eines Vorgangs im Handel, etwa „verschickt“.

Wants
:   Die Wunschliste bei Cardmarket. Die App schreibt Text, den man dort einfügt.

Bracket
:   Eine Stufe im Bracket-System von Wizards für EDH (`CommanderBracket`).

## Technik

Dienst
:   Eine Klasse, die den Zustand eines Bereichs hält, in die Datenbank schreibt und Änderungen meldet (`ChangeNotifier`). Siehe [Zustand und Dienste](../architektur/zustand.md).

`meta`
:   Die Schlüssel-Wert-Tabelle der Datenbank. Sie hält Einstellungen und Stände, etwa wann eine Quelle zuletzt geprüft wurde.

Isolate
:   Ein eigener Ausführungsstrang von Dart ohne geteilten Speicher. Die App nutzt Isolates für lange Importe und Bildarbeit, damit die Oberfläche flüssig bleibt. Siehe [Datenbank](../daten/datenbank.md#isolates).

ETag
:   Eine Kennung, die ein Server zu einer Datei mitschickt. Die App schickt sie bei der nächsten Anfrage mit und bekommt die Datei nur, wenn sie sich geändert hat.

Kanal
:   Eine Verbindung zwischen Dart und dem nativen Code von Android oder iOS (`MethodChannel`). Siehe [Plattform](../architektur/plattform.md).

Hintergrundlauf
:   Ein kurzer Lauf der App ohne Oberfläche, den das Betriebssystem startet. Die App nutzt ihn nur für [Preisalarme](../funktionen/preisalarme.md#prufung-im-hintergrund).

Sicherung
:   Eine JSON-Datei mit allem, was der Nutzer angelegt hat. Siehe [Sicherung](../daten/sicherung.md).

Geteilte Sammlung
:   Eine HTML-Datei mit einem Ausschnitt der Bibliothek, zum Ansehen im Browser und zum Einlesen in die App. Siehe [Sammlung teilen](../funktionen/teilen.md).
