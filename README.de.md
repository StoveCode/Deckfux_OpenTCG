<p align="right"><a href="README.md">English</a> · <b>Deutsch</b></p>

<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Symbol von Deckfux">
</p>

<h1 align="center">Deckfux</h1>

<p align="center">
  <b>Scanner und Sammlung für Magic: The Gathering und Yu-Gi-Oh!</b><br>
  Karten mit dem Handy scannen, die Sammlung mit Cardmarket-Preisen führen, Decks bauen, Handel im Blick.<br>
  Ohne Konto, ohne Werbung, ohne Abo, ohne eigenen Server.
</p>

<p align="center">
  <a href="https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest"><img src="https://img.shields.io/github/v/release/StoveCode/Deckfux_OpenTCG?label=Version&color=0E5A49" alt="Neueste Version"></a>
  <img src="https://img.shields.io/badge/Plattform-Android%20%7C%20iOS-4E5A55" alt="Android und iOS">
  <img src="https://img.shields.io/badge/Flutter-3.38-02569B?logo=flutter&logoColor=white" alt="Flutter 3.38">
  <a href="LICENSE"><img src="https://img.shields.io/badge/Lizenz-PolyForm%20Noncommercial%201.0.0-0E5A49" alt="PolyForm Noncommercial 1.0.0"></a>
  <a href="https://ko-fi.com/stovecode"><img src="https://img.shields.io/badge/Ko--fi-Kaffee%20ausgeben-FF5E5B?logo=ko-fi&logoColor=white" alt="Ko-fi"></a>
</p>

<p align="center">
  <a href="https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest"><b>Für Android laden</b></a>
  &nbsp;·&nbsp; <a href="#was-die-app-kann">Was die App kann</a>
  &nbsp;·&nbsp; <a href="#installieren-und-updates">Installieren</a>
  &nbsp;·&nbsp; <a href="#unterstützen">Unterstützen</a>
  &nbsp;·&nbsp; <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/screenshots/ios/bibliothek.jpg" width="200" alt="Bibliothek mit Wert der Sammlung">
  <img src="docs/screenshots/ios/karte.jpg" width="200" alt="Karte mit Kartentext und Versionen">
  <img src="docs/screenshots/ios/decks.jpg" width="200" alt="Decks mit Wert und Abgleich">
  <img src="docs/screenshots/ios/edh.jpg" width="200" alt="EDH-Deck mit Commander und Bracket">
</p>

> Die App spricht Deutsch oder Englisch: Wahl beim ersten Start, jederzeit änderbar in den Einstellungen.
> Karten auf Deutsch und Englisch; Kartennamen und Kartentexte bleiben in der Sprache der Karte.
> Beim ersten Start wählst du auch deine Spiele: Magic, Yu-Gi-Oh oder beide. Die App zeigt dann nur, was dazugehört;
> Karten und Decks eines abgewählten Spiels sind ausgeblendet, nicht gelöscht.

## Was die App kann

### Scan

Karte in den Rahmen halten. Deckfux liest Name, Set-Nummer und Druckcode auf
dem Gerät (Google ML Kit), vergleicht das Motiv und schlägt die Karte nach.
Ist sie sicher erkannt, liegt sie sofort in der Bibliothek, sonst fragt die
App nach der Version. Auto-Zoom, Fokus, Helligkeit und Lesbarkeit helfen beim
winzigen Druckcode. Seit 1.20.1 zählen verlesene Titel und gleich aussehende
Druckcodes (RAOS und RA05) zusammen, so entscheidet der Scan früher, und er
wartet nie länger als etwa sechseinhalb Sekunden. Seit 1.21.2 gilt: Karte und
Druck erkannt heißt sicher. Ein halb oder verlesener Druckcode bzw. eine
Sammlernummer wird locker gegen die Drucke der erkannten Karte abgeglichen
(„RA-O5“ genügt bei Yu-Gi-Oh, wenn die Karte in diesem Set steht; dieselbe
Karte mehrmals im Set zählt wie eine Seltenheit; „69/244“ findet bei Magic
169/244). Bei einer Rückfrage steht der passendste Druck oben und ist
vorgewählt. Seit 1.21.3 findet ein verlesener Titel die Karte auch mit
zusammengezogenen Wörtern („DOGMATIKALEURDELIS“), und „1. Auflage“ neben
dem Kartencode gilt nicht mehr als Bruchstück des Druckcodes. „Auto“ erkennt das Spiel am
Kartentext (Typzeile in Klammern, Monster und Beschwörung bei Yu-Gi-Oh;
Kreatur, Bibliothek, Schlachtfeld, Mana bei Magic), sonst am Titel, und liest
und sucht dann wie der feste Modus. Ein Titel, dessen erste Buchstaben fehlen,
findet die Karte trotzdem, zur Rückfrage. Seit 1.21.5 findet der Scan eine
Karte, deren Titel und Kartencode er nicht lesen kann, über ihr Motiv: Zu
jedem Kartenmotiv gibt es eine kurze Prüfsumme (Bild-Hash, pHash mit 256 Bit),
die App lädt die Dateien dafür von GitHub (Yu-Gi-Oh etwa 0,5 MB, Magic etwa
2,6 MB). Eine so gefundene Karte kommt immer als Rückfrage. Seit 1.21.6
geht, was von einer eben übernommenen Karte gelesen wurde, nicht mehr auf die
nächste über (ein Stapel ohne leeres Bild dazwischen), eine verworfene Karte
wird gleich neu gelesen, und der Bild-Hash zählt auch als zweiter Beleg, wenn
nur eine Kennung gelesen wurde. Eine Yu-Gi-Oh-Karte, die Cardmarket noch
nicht führt, wird trotzdem übernommen und bekommt ihr Produkt später. Seit
1.22.2 zählt bei Yu-Gi-Oh auch der gelesene Kartentext als zweiter Beleg,
etwa wenn der Titel unlesbar ist und nur der Druckcode zu einer Karte führt.
Die App speichert dafür die Kartentexte auf Englisch (YGOPRODeck) und, mit
den deutschen Daten, auf Deutsch (yaml-yugi), zusammen rund 10 MB. Liegt eine
Karte 6,5 s im Rahmen, ohne dass sie gefunden wurde, sucht der Scan mit dem,
was er bis dahin gelesen hat, und zeigt die Vorschläge; „Nicht erkannt“ mit
„Von Hand“ kommt erst nach 30 s. Bei Magic mit deutschem Titel stehen die
Drucke vorn, die es auf Deutsch gibt, die übrigen sind eingeklappt, und eine
verlesene Copyright-Zeile („CI993-2010“) zählt als Jahr. „Keine Rückfragen“
(Doppelhaken im Scan oder Einstellungen, Scan; Vorgabe aus) übernimmt auch
eine nicht sicher erkannte Karte sofort, die wahrscheinlichste; die
Rückmeldung sagt „Nicht sicher, bitte prüfen“, und der Eintrag bleibt
„Version prüfen“. Seit 1.23.1 liest der Scan die Set-Zeile neuer
Magic-Karten auch, wenn die Texterkennung den kleinen Punkt verliert („FRC
DE“, „FRC e DE“) oder den Zeichnernamen anhängt, und ein Set-Kürzel zählt
schon nach einem Bild, wenn es mit Nummer und Titel zu genau einem Druck
führt (Dämmerung der Weißen Sonne trägt in ONE und FRC die Nummer 38).
Spielsteine erkennt der Scan am T vor der Nummer („T 0011 · FRA“): Sie
liegen in den Daten im Spielstein-Set (TFRA), nicht bei der Karte FRA 11.
Englische Spielsteine sind über Set, Nummer und Namen sicher. Deutsche
Namen von Spielsteinen führt Scryfall nicht; ein deutscher Spielstein gilt
als sicher, wenn Set und Nummer lesbar sind und das Motiv im Bild passt,
sonst kommt eine Rückfrage. Das Scan-Protokoll zeigt die Zeit je
Bild und wann das Spiel erkannt war. Die Suche von Hand verzeiht
Tippfehler. Solange der Scan offen ist, sperrt sich der Bildschirm nicht von
selbst.

Eine kleine Anzeige im Kamerabild sagt, wohin gescannte Karten kommen: in die
Bibliothek, gleich in einen Ordner oder in ein Deck (Hauptdeck oder Sideboard;
bei Yu-Gi-Oh entscheidet die Karte selbst zwischen Main und Extra Deck). Jede
gescannte Karte liegt in der Bibliothek. Im Deck füllt sie zuerst, was auf der
Liste noch fehlt, sonst kommt sie dazu: So hakt man eine fertige Liste ab oder
baut ein Deck aus dem Stapel. Seit 1.29.2 gilt das für das ganze Deck: Fehlt
die Karte im Extra Deck und der Umschalter steht auf „Side“, füllt der Scan das
Extra Deck, statt die Karte ein zweites Mal ins Side Deck zu legen, und die
Rückmeldung sagt „Fehlte in … · jetzt da“. Seit 1.29.3 zählt die Zeile unten
im Scan dann das ganze Deck („Red Rockket · 69 von 70 da“), und ein Tippen
darauf öffnet genau dieses Deck. Seit 1.29.6 sagt die Rückmeldung bei einer Karte,
die mehrfach auf der Liste steht, wie viele davon jetzt da sind („Fehlte in Red
Rockket · jetzt 2 von 3 da“), und die Zeile unten nennt immer den Bereich des
Decks. Ist ein Deck das Ziel, steht seit 1.27.0 der
Umschalter „Main | Side“ daneben: Ein Tippen, und die nächsten Karten gehen ins
Side Deck (bei Magic ins Sideboard) statt ins Main Deck. Wer nur Yu-Gi-Oh nutzt, findet den Schalter
„Seltenheit abfragen“ direkt oben im Scan, wer nur Magic nutzt, dort „Foil
abfragen“. Damit fragt der Scan bei Magic-Karten, die es normal und als Foil
gibt, welches von beiden es ist. Karten, die es nur als Foil gibt, sind immer
Foil.

Seit 1.28.0 gibt es „Nur scannen“: der Schalter oben im Blatt „Scannen in“
(Tippen auf die Anzeige im Kamerabild) und in den Einstellungen unter „Scan“,
zu Beginn aus. Damit kommt keine gescannte Karte in die Bibliothek. Ist ein
Deck das Ziel, kommt sie trotzdem ins Deck: So scannt man eine Deckliste ein,
auch mit Karten, die man nicht besitzt. Ohne Deck zeigt der Scan die Karte nur,
mit Bild, Druck und Preisen; Antippen zeigt alle Preise und den Kartentext,
das Plus legt sie doch ab. Dasselbe gilt auf der Seite „Mehrere Karten“.

Seit 1.29.0 gibt es „Akku sparen“, zu Beginn aus: der Schalter steht in den
Einstellungen ganz oben unter „Scan“ und seit 1.29.1 auch direkt im Scan im
Kamera-Feld (Symbol rechts oben im Kamerabild). Damit liest der Scan die ersten Bilder einer Karte so zügig wie sonst und
danach seltener (fünfmal je Sekunde; dreimal, solange die übernommene Karte
noch daliegt), die Kamera liefert 15 statt 30 Bilder je Sekunde, und nach rund
45 Sekunden ohne Karte ruht sie: Das Handy darf sich dann wieder von selbst
sperren, ein Tippen weckt die Kamera. Im Messlauf mit 54 Karten brauchte der
Scan damit halb so viele Aufrufe der Texterkennung, bei gleichem Ergebnis und
gleicher Zeit bis zur Karte. 4K steht mit „Akku sparen“ nicht zur Wahl.

Seit 1.21.3 ist „Mehrere Karten“ zu Beginn aus: Es erkennt öfter falsch als der
Einzelscan, der genauso schnell ist. Eingeschaltet wird es in den Einstellungen
unter Scan. „Mehrere“ im Kamerabild nimmt ein Foto mit mehreren Karten auf, am besten bis
zu neun nebeneinander, aus mindestens 25 cm. Zoom, Licht und Scharfstellen per
Tipp gibt es dort wie im Scan. Seit 1.20.0 löst die Seite selbst aus, sobald das
Bild ruhig ist (ein Ring um den Auslöser zeigt, wie lange noch), und danach
erst wieder, wenn eine andere Seite im Bild liegt. Zeigt ein Foto doch dieselben
Karten wie das davor, sind sie nicht abgehakt („Doch abhaken“ holt die Haken
zurück). Mit Autofokus folgen dem Foto zwei weitere, scharfgestellt oben und
unten (Fokusreihe): Eine Binderseite liegt selten ganz flach, und aus 25 cm
reicht die Schärfe nur wenige Zentimeter in die Tiefe. Die beiden werden nur
für Karten gelesen, die nach dem ersten Foto offen sind, und gelten nur, wenn
der Druck darin belegt und eindeutig einer Karte zuzuordnen ist. Das
Einstell-Symbol neben dem Licht öffnet dasselbe Feld wie im Scan: Zoom,
Autofokus, Helligkeit (automatisch oder von Hand), Fokusreihe, selbst auslösen
und die volle Auflösung, alles auch unter Einstellungen, Scan. Am iPhone ab 14
Pro fotografiert die Seite von selbst mit der vollen Auflösung von 48 MP: Der
kleine Druckcode ist im Foto dann doppelt so groß, die Version wird öfter
erkannt. Seit 1.16.2 legt das iPhone dabei mehrere Bilder übereinander (weniger
Rauschen, schärfere kleine Schrift); dafür das Handy beim Auslösen kurz ruhig
halten. Danach stehen sie in einer Liste: Sicher erkannte sind
abgehakt, bei den übrigen fragt die Zeile nach der Version. Drucke aus Sets,
die auf der Seite schon feststehen, stehen dabei vorn, danach Sets, aus denen
schon Karten in der Bibliothek liegen (das ordnet nur, gewählt wird von Hand).
Den Druckcode (bei Magic Sammlernummer und Set unten links) liest die App aus
dem einen Foto, Karte für Karte aus einem vergrößerten Ausschnitt. Bleiben
Karten offen, weil mehrere Drucke in Frage kommen oder der Druck noch nicht
bestätigt ist, geht danach die Kamera wieder an (seit 1.17.0 für Yu-Gi-Oh, seit
1.18.0 auch für Magic, „Schwenk“): Langsam über die gelb markierten Karten
fahren, aus dem Abstand, den der Hinweis nennt (am iPhone etwa 25 cm, näher
stellt die Hauptkamera nicht scharf), die App liest dabei Druckcode oder Nummer
mit. Seit 1.20.0 stellt der Schwenk selbst scharf, am iPhone jeweils auf die
Schrift der Karte in der Mitte, liest von mehreren Bildern kurz nacheinander das
schärfste und regelt die Helligkeit wie der Scan; Antippen stellt dort scharf. Abgehakt wird eine
Karte nur, wenn ihr Druck gelesen ist und
klar ist, welche Karte der Seite es war. Liegt dieselbe Karte mehrfach auf der
Seite, belegt seit 1.20.0 jeder gelesene Druck ein Exemplar: Zwei Codes im
selben Bild oder zwei verschiedene Drucke belegen zwei. Welches Exemplar im Bild
war, erkennt die App an den Nachbarkarten (etwa die Karte links daneben). Was
so nicht belegt ist, rückt nur in der Auswahl nach vorn. Ein Titel, dessen
Anfang unter der Hülle liegt („KORD COOLIA“), zählt mit Druckcode, wenn keine
andere Karte des Sets so heißt. Bei Pendel-Karten liest die App den Code unten
links in der Zeile mit ATK und DEF. Der Schwenk endet
von selbst, wenn nichts mehr offen ist oder eine Minute lang kein Code
dazukommt, oder mit dem Kreuz. Gibt auch das den Code nicht her, steht im Blatt
einer offenen Karte als Rückfall „Druckcode nah fotografieren“ (bei Magic
„Nummer nah fotografieren“, seit 1.18.0): Der Code wird mit den Drucken der Karte
verglichen und wählt die Version; passt er zu keinem, wird die Karte mit dem
Code neu gesucht (auch bei „Nicht sicher“ und „Nicht erkannt“). Bei Magic wählt
eine Nummer allein nur, wenn genau ein Druck der Karte sie trägt. Im Menü einer
abgehakten Karte steht bei Yu-Gi-Oh „Seltenheit wählen“, bei Magic „Foil oder
normal wählen“. In die Bibliothek
kommen die abgehakten Karten erst mit „Speichern & weiter“ oder „Fertig“; mit
„Speichern & weiter“ bleibt die Seite offen, so geht ein Binder Seite für
Seite durch. „Nochmal“ macht das Foto neu, ohne zu speichern, Zurück bricht
ab. Eine Karte, deren Titel nicht lesbar ist (etwa in Goldfolie), steht als
unbekannte Karte zum Suchen da. Steht der Scan
auf einem Spiel und liegt eine Karte des anderen im Rahmen, bietet die App an
umzuschalten. Die Fotoseite findet jede Karte an ihrem Umriss und rückt sie vor
dem Lesen gerade, so gehen auch ein schräg gehaltenes Foto, gedrehte Karten und
eine ganze Binderseite. Das Ziel (Bibliothek, Ordner oder Deck) lässt sich
direkt auf der Seite wählen, so landet eine Binderseite gleich in einem Ordner.
Seit 1.20.1 stehen dort auch die Modi Auto, Magic und Yu-Gi-Oh wie im Scan
(nur, wenn beide Spiele gewählt sind); ein Deck als Ziel stellt sein Spiel ein.

<p align="center">
  <img src="docs/screenshots/ios/scan-auswahl.jpg" width="200" alt="Version wählen nach dem Scan">
  <img src="docs/screenshots/ios/scan-ziel.jpg" width="200" alt="Wählen, wohin gescannte Karten kommen: Bibliothek, Ordner oder Deck">
  <img src="docs/screenshots/ios/scan-mehrere.jpg" width="200" alt="Foto mit mehreren Karten: übernommene und offene Karten in einer Liste">
  <img src="docs/screenshots/ios/suche.jpg" width="200" alt="Suche von Hand mit Vorschlägen">
</p>

### Bibliothek

Stückzahl, Zustand, Sprache, Foil, Einkaufspreis, Seltenheit (Yu-Gi-Oh, von
Hand), Trendpreis und Gesamtwert. Bei Yu-Gi-Oh führt Cardmarket jede
Seltenheit als eigene Version; welche welche ist, steht nur auf der Webseite.
Bekommt ein Exemplar eine Seltenheit, öffnet Deckfux seit 1.21.4 die Seiten
dieser Versionen einmal unsichtbar im Hintergrund und liest die Seltenheit aus
Adresse und Titel; danach gilt der Preis deiner Seltenheit. Zeigt Cardmarket
dabei seine Browserprüfung, wartet die App, bis du den Cardmarket-Tab wieder
geöffnet hast. Liegen mehrere Exemplare desselben Drucks da, fragt die Zeile
„Seltenheit“ seit 1.27.0, für wie viele die Wahl gilt; die übrigen bleiben,
wie sie sind, etwa zwei als Ultra Rare und eines als Secret Rare. Die
Kartenansicht zeigt Bild, Kartentext
auf Deutsch oder Englisch und jede Version, die du hast, zum Aufklappen und
Bearbeiten. Suche auf Deutsch und Englisch, Liste oder Album, als Text
kopieren, Liste einfügen, Sammlung als HTML-Datei mit Kartenbildern teilen
(alles, ein Spiel oder einzelne Ordner).

Ordner sagen, wo eine Karte liegt, etwa in einer Kiste oder einer Mappe:
einzelne Exemplare oder alles Angezeigte auf einmal hineinlegen, danach
filtern. Ein Filterblatt fasst den Rest zusammen: Wert (etwa alles ab 10 €),
Set, Seltenheit, Zustand, Sprache und Foil.

Karteneigenschaften (seit 1.26.0): Oben im Filterblatt wählst du das Spiel,
darunter stehen nur noch dessen Eigenschaften. Bei Magic sind das Kartentyp
(Kreatur, Hexerei, Spontanzauber, Spielstein …), Farbe samt „Mehrfarbig“,
Manawert und Übertyp, dazu Untertyp, Schlüsselwort, Stärke und
Widerstandskraft. Bei Yu-Gi-Oh sind es Kartenart (Monster, Zauber, Falle,
Spielmarke), Monsterart (Normal, Effekt, Ritual, Fusion, Synchro, Xyz, Link,
Pendel), Attribut, Stufe oder Rang, Zauber- und Fallenart und Fähigkeit
(Empfänger, Flipp …), dazu Typ, Archetyp, Link-Wert, Pendelbereich, ATK und
DEF. Zur Wahl steht nur, was in deiner Bibliothek vorkommt. Ein Spiel, das in
den Einstellungen abgewählt ist, taucht nicht auf; mit nur einem Spiel
entfällt die Wahl. Seit 1.26.1 liest sich das Blatt von oben nach unten: Jeder
Abschnitt zeigt nur, was zur Wahl darüber passt (mit „Zauber“ fallen
Monsterart, Attribut und Stufe weg), und unter der Überschrift bleiben das
Ergebnis und „Zurücksetzen“ stehen. Bei den Farben reicht ohne Zusatz eine der
gewählten; „Mehrfarbig“ zeigt nur Karten mit genau den gewählten Farben
(Schwarz und Rot: nur die schwarz-roten), „Einfarbig“ nur Karten mit einer
einzigen Farbe.

Mehrere Karten auf einmal (seit 1.24.0): Ein langer Druck auf eine Karte oder
„Auswählen“ im Menü beginnt die Auswahl, Tippen nimmt Karten dazu oder weg.
Oben stehen Zahl und Wert der Auswahl, unten drei Knöpfe: „Ordner“ legt die
gewählten Karten in einen Ordner, „Bearbeiten“ setzt Zustand, Sprache, Foil,
Seltenheit, Proxy und Einkaufspreis für alle, und hinter „Mehr“ stehen ins
Deck legen (seit 1.25.0), zum Verkauf vormerken, nur die Auswahl teilen oder
exportieren und entfernen (mit Rückfrage).

Gemeinsam scannen (seit 1.24.0): Wer mitscannt, teilt seine Sammlung als Datei.
In der geöffneten Sammlung führt der Knopf „In meine Bibliothek übernehmen“
zu einer Rückfrage: Sie nennt, wie viele Karten dazukommen, und lässt einen
Ordner als Ziel wählen. Erst ihr Knopf legt die Karten in die eigene
Bibliothek; „Rückgängig“ nimmt sie gleich danach wieder heraus. Schickt
dieselbe Person später einen neuen Stand, weiß Deckfux, was schon übernommen
ist, und nimmt auf Wunsch nur, was dazugekommen ist.

Ein Tippen auf den Wert der Sammlung öffnet die Seite „Wert“: der Verlauf als
Linie, die Gewinner und Verlierer unter deinen Karten und, für Karten mit
Einkaufspreis, Gewinn und Verlust seit dem Kauf. Den Verlauf schreibt die App
selbst mit, an jedem Tag, an dem sie läuft; er beginnt deshalb mit der
Installation von Version 1.5.0. Die Linie zeigt die Karten, die heute in der
Bibliothek liegen, zu den Preisen des jeweiligen Tages: Hinzufügen und
Entfernen zählen nicht als Gewinn oder Verlust. Im Blatt jeder Karte zeigt „Preisverlauf“,
wie sich ihr Preis seitdem bewegt hat.

<p align="center">
  <img src="docs/screenshots/ios/wert.jpg" width="200" alt="Wert der Sammlung im Verlauf, Gewinner und Verlierer">
  <img src="docs/screenshots/ios/album.jpg" width="200" alt="Bibliothek als Album">
  <img src="docs/screenshots/ios/bibliothek-dunkel.jpg" width="200" alt="Bibliothek dunkel">
  <img src="docs/screenshots/ios/album-dunkel.jpg" width="200" alt="Album dunkel">
</p>

### Decks

Formate für Magic (Standard, Pioneer, Modern, Legacy, Vintage, Pauper, EDH,
Brawl, Limited) und Yu-Gi-Oh (Advanced, Traditional, Speed Duel, GOAT,
Edison) mit Hinweisen zu den Regeln. Die Bannlisten von Magic und die Liste
der verbotenen und limitierten Karten von Yu-Gi-Oh gleicht die App einmal am
Tag ab (und auf Knopfdruck unter Einstellungen, Kartendaten), je Karte und je
Format: in Modern verboten, in Vintage eingeschränkt, in GOAT limitiert. GOAT,
Edison und Speed Duel prüfen auch den Kartenpool. Die Bibliothek filtert nach
Format und nach dem Stand auf der Bannliste. EDH mit Commander, Farbidentität
und den Commander Brackets: Game Changer, Massen-Landzerstörung, Extrazüge und
Zwei-Karten-Combos. Zu jeder Karte steht, wie viele du hast, Proxys lassen
sich markieren, Fehlendes geht als Wants-Liste zu Cardmarket.

Ein Deck hat seine Bereiche: Hauptdeck und Sideboard bei Magic, Main, Extra
und Side Deck bei Yu-Gi-Oh. Fusions-, Synchro-, Xyz- und Link-Monster legt
Deckfux selbst ins Extra Deck. Eingefügte Listen bringen ihre Bereiche mit
(Arena, Moxfield, MTGO, YDK), kopierte Listen nennen sie. Die Statistik zeigt
Manakurve, Farben und Kartentypen, bei Yu-Gi-Oh Monster, Zauber und Fallen.
Die Probehand mischt das Deck und zieht die Starthand, bei Magic mit Mulligan.
Ordner fassen Decks zusammen, etwa für ein Turnier oder für Ideen; die
Deckliste zeigt auf Wunsch nur einen Ordner.

Zum Spielen zählt Deckfux die Lebenspunkte (Symbol oben im Reiter Decks und
oben in jedem Deck); Spiel, Format und Spielerzahl wählt man über den Feldern: bei
Magic ein Feld je Spieler für zwei bis sechs Spieler, mit Gift,
Commander-Schaden und weiteren Marken, bei Yu-Gi-Oh ein Rechner für die Life
Points beider Spieler. Jeder Spieler hat seine Farbe: Sie wird zum Spielstart
gelost und lässt sich mit dem Namen ändern. Dazu Würfel, Münze, das Los, wer
beginnt, und ein Verlauf mit Rückgängig.

<p align="center">
  <img src="docs/screenshots/ios/deck.jpg" width="200" alt="Yu-Gi-Oh-Deck">
  <img src="docs/screenshots/ios/edh-dunkel.jpg" width="200" alt="EDH-Deck dunkel">
  <img src="docs/screenshots/ios/decks-dunkel.jpg" width="200" alt="Decks dunkel">
</p>

### Handel, Cardmarket und mehr

- **Handel:** Verkauf (vorgemerkt, verkauft, zu verschicken, verschickt,
  angekommen) und Einkauf mit Status und Wants-Liste. Lange drücken wählt
  mehrere Einträge aus; unten steht dann, was mit ihnen geschieht: Status
  setzen, kopieren, löschen. Deckfux kauft und verkauft nicht selbst. Seit
  1.22.1 greifen Handel und Bibliothek ineinander: Beim Verkauf verlässt
  genau das vorgemerkte Exemplar die Bibliothek, der Schritt zurück auf
  „vorgemerkt“ legt es wieder hin, und ein angekommener Einkauf bringt
  seinen Preis als Einkaufspreis mit. Seit 1.29.7 nennt eine Zeile den Preis
  eines einzelnen Exemplars nur einmal und zeigt Zustand und Sprache auch
  neben einer langen Yu-Gi-Oh-Seltenheit vollständig. Seit 1.32.0 sucht das
  Feld im Handel schon beim Tippen: Unter „Verkauf“ stehen die passenden
  Karten der Bibliothek darunter (ein Tippen merkt ein Exemplar vor), unter
  „Einkauf“ die passenden Karten aus den Kartendaten (ein Tippen führt zu
  den Versionen).
- **Verkaufsvorschlag:** zeigt, welche Karten der Sammlung ab einem Betrag
  wert sind und sich zu verkaufen lohnen. Karten antippen und unten zum
  Verkauf vormerken, oder alle auf einmal. Was ein Deck braucht, steht
  getrennt.
- **Preisalarm:** Wunschpreis für eine Karte setzen. Deckfux meldet sich,
  sobald der Cardmarket-Preis ihn erreicht, wenn das Handy es zulässt auch
  als Mitteilung bei geschlossener App.
- **Preis einer Karte:** der Trend von Cardmarket oder der niedrigste Preis,
  wählbar in den Einstellungen.
- **Cardmarket:** die Webseite in der App, mit deinem eigenen Konto.
- **Kartenbilder:** lädt die App erst, wenn eine Karte gescannt oder
  angezeigt wird, und behält sie dann. Wer mag, lädt sie vorab: alle eines
  Spiels oder einzelne Sets über die Suche, auf Wunsch nur im WLAN.
- **Datenverkehr:** „Über Deckfux“ nennt jede Verbindung der App: was sie
  wann wohin sendet.
- **Hell und dunkel**, oder wie das Gerät.
- **Sicherung** als Datei, etwa für ein neues Handy: Bibliothek mit Ordnern, Decks, Handel, Preisalarme, Wertverlauf
  und seit 1.35.0 auch die Einstellungen, die je Karte gemerkte Version, der Preisverlauf jeder Karte, geteilte
  Sammlungen anderer und was die App über Seltenheiten bei Cardmarket gelernt hat. Kartendaten, Preise und Bilder
  stehen nicht darin, die lädt die App neu. Beim Importieren prüft die App die Datei zuerst; scheitert etwas,
  bleibt alles, wie es war. Unter „Sicherung und Löschen“ lassen sich auch alle Daten der App löschen; danach
  beginnt sie wie beim ersten Start.
- **Updates** aus diesem Repository, einmal am Tag geprüft (Android).

<p align="center">
  <img src="docs/screenshots/ios/handel.jpg" width="200" alt="Verkauf mit Status">
  <img src="docs/screenshots/ios/verkaufsvorschlag.jpg" width="200" alt="Verkaufsvorschlag: Karten ab einem Betrag, Karten aus Decks getrennt">
  <img src="docs/screenshots/ios/preisalarm.jpg" width="200" alt="Preisalarme: erreicht und wartend">
  <img src="docs/screenshots/ios/ueber.jpg" width="200" alt="Über Deckfux">
</p>

### Auf Android

<p align="center">
  <img src="docs/screenshots/android/bibliothek.jpg" width="200" alt="Bibliothek auf Android">
  <img src="docs/screenshots/android/karte.jpg" width="200" alt="Kartenansicht auf Android">
  <img src="docs/screenshots/android/deck.jpg" width="200" alt="Yu-Gi-Oh-Deck auf Android">
  <img src="docs/screenshots/android/album-dunkel.jpg" width="200" alt="Album dunkel auf Android">
</p>

<sub>Bildschirmfotos mit Beispielkarten, Preise von Cardmarket vom 3. Dezember 2026.</sub>

**Android und iPhone im Vergleich** (Stand 1.35.1, 20.12.2026): Beide Apps
kommen aus demselben Code und haben dieselben Funktionen. Nur am iPhone gibt
es vier Dinge, die an dessen Kamera hängen: den Schärferegler bei
ausgeschaltetem Autofokus (unter Android stellt einmal Antippen scharf), den
auf den Nahbereich beschränkten Autofokus, Fotos mit 48 Megapixeln auf der
Seite „Mehrere Karten“ und den Fokus je Karte beim Schwenk. Nur unter Android
gibt es die Prüfung auf Updates in der App. Den Preisalarm prüft Android im
Hintergrund etwa alle vier Stunden, das iPhone dann, wenn iOS es zulässt.
Ein Kamerabild liest der Scan im Android-Emulator in 57 bis 80 ms, im
iPhone-Simulator in 38 bis 50 ms (`integration_test/tempo_test.dart`, 16
Testfotos): Die Texterkennung von Google arbeitet unter Android alle
Lesedurchgänge einer App nacheinander ab, am iPhone laufen beide zugleich.
Auf echten Geräten ist dieser Vergleich nicht gemessen.

Angeglichen in 1.35.1. Unter Android: Die Zurück-Taste beendet in Bibliothek
und Handel nur noch die Auswahl (vorher wechselte sie zugleich zum Scan);
„Druckcode nah fotografieren“ stellt durchgehend scharf wie der Scan; ist die
Kamera verweigert, führt ein Knopf in die Einstellungen; das Mikrofon steht
nicht mehr unter den Berechtigungen; ein Dateifeld auf einer Cardmarket-Seite
öffnet die Dateiauswahl; mit „Kamera in 4K“ liest der Scan nur noch den
Bereich der Karte. Am iPhone: Wischen vom linken Rand blättert im
Cardmarket-Reiter zurück; das Foto des Druckcodes geht direkt an die
Texterkennung statt über eine neu gespeicherte Datei (im Simulator 0,3 statt
2,6 s bei 12 Megapixeln, gleich gelesen;
`integration_test/fotodatei_test.dart`).

## Installieren und Updates

**Android:** `Deckfux-x.y.z-android.apk` aus dem
[neuesten Release](https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest)
laden und auf dem Handy öffnen (einmal das Installieren aus dem Browser
erlauben). Einmal am Tag sieht Deckfux bei den Releases dieses Repositorys
nach. Gibt es eine neuere Version, meldet die App das und bietet die neue APK
an (Einstellungen, Über Deckfux, abschaltbar). Updates installieren sich über
die alte Version und behalten alle Daten, weil jedes Release mit demselben
Schlüssel signiert ist.

**iOS:** Es gibt keine Fassung im App Store. Selbst mit Xcode bauen
(`ios/Runner.xcworkspace`, eigenes Team zum Signieren wählen).

Beim ersten Start bietet die App die Kartendaten an (Magic rund 81 MB,
deutsche Magic-Namen rund 408 MB, Yu-Gi-Oh rund 4 MB, deutsche Yu-Gi-Oh-Namen
rund 25 MB), nur für die gewählten Spiele. Ohne sie sucht sie online.

Wie ein Release entsteht: [RELEASING.md](RELEASING.md).

## Unterstützen

Deckfux ist kostenlos, ohne Werbung und ohne Abo. Wenn dir die App hilft,
freue ich mich über einen Kaffee:

<p>
  <a href="https://ko-fi.com/stovecode"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Deckfux auf Ko-fi unterstützen"></a>
</p>

Fehler und Ideen gern als [Issue](https://github.com/StoveCode/Deckfux_OpenTCG/issues).

## Alles im Detail

- **Scan:** Karte in den Rahmen halten. Ist sie sicher erkannt, liegt sie
  sofort in der Bibliothek (grüner Rahmen und Meldung), sonst steht die Auswahl mit
  Set (bei Magic mit Seltenheit) da. Deutsche und englische Karten. Der Zoom stellt sich
  selbst so ein, dass die Karte den Rahmen füllt, und die Kamera stellt von
  selbst auf die Karte scharf, die Helligkeit regelt sich gegen Spiegelungen
  nach. Die kleine Anzeige oben rechts zeigt, was gerade aktiv ist (Zoom,
  Fokus, Lesbarkeit, 4K, Helligkeit); antippen öffnet das Feld für Zoom
  (Regler, Auto-Zoom als eigener Schalter), Schärfe (auf dem iPhone auch von
  Hand), Helligkeit und Lesbarkeit (Schärfen, Kontrast, nur der Streifen um
  Druckcode oder Sammlernummer). Zwei Finger zoomen, Antippen stellt an der Stelle scharf
  (Quadrat als Rückmeldung). Solange der Scan vorn ist, bleibt der Bildschirm
  an; in anderen Reitern und in den Einstellungen gilt die Sperre des Geräts.
  Die Karte muss den Rahmen nicht genau füllen: Der Scan findet sie an ihrem
  Text und liest sie dort, wo sie liegt. „Mehrere“ oben im Kamerabild öffnet
  das Foto mit mehreren Karten (eigene Kamera in voller Auflösung, Zoom mit
  1,5-fach zu Beginn, weil die Hauptkamera des iPhones erst ab etwa 20 cm
  scharf stellt, Licht, Scharfstellen per Tipp, Auslöser, danach die Liste: Haken für übernommen, Pfeil für „bitte wählen“, Lupe für
  nicht erkannt; Antippen einer übernommenen Karte nimmt sie wieder heraus
  oder fragt bei Yu-Gi-Oh nach der Seltenheit). Steht der Umschalter auf
  Magic oder Yu-Gi-Oh und liegt eine Karte des anderen Spiels im Rahmen,
  fragt die App, ob sie umschalten soll. Ein Deck als Ziel stellt den
  Umschalter auf dessen Spiel; mit einem anderen Ziel steht er wieder auf
  Auto. Auf der Fotoseite sucht die App die Umrisse der Karten und rückt jede
  vor dem Lesen gerade; das letzte Foto bleibt im Cache als
  `letztes_foto.jpg`, damit sich ein Fehlgriff nachstellen lässt.
- **Bibliothek:** Stückzahl, Zustand, Sprache, Foil, Einkaufspreis, Trendpreis
  je Karte und Gesamtwert. Seit 1.22.0 lassen sich Exemplare als Proxy
  markieren (Schalter im Kartenblatt, bei mehreren Exemplaren mit Stückzahl):
  Proxys lassen sich nicht zum Verkauf vormerken, zählen nicht zum Wert und
  decken im Deck die Karte als vorhanden („· 1 Proxy“); Teilen und
  CSV-Export lassen sie weg, die Sicherung behält sie. Seit 1.22.1 nennt
  das Kartenblatt die Decks, in denen die Karte steht, seit 1.29.2 mit der Stückzahl dort („Im Deck: 1× …“);
  „Aus der Bibliothek entfernen“ fragt seitdem nach, wie die Mehrfachauswahl. Seit 1.29.3 steht dort auch,
  wie viele Exemplare im Handel zum Verkauf vorgemerkt sind, und das Album zeigt unter jeder Karte den Wert
  eines Exemplars, bei mehreren Versionen die Spanne („13,22–39,83 €“); die Liste nennt sie dort vor der Summe. Seit 1.29.6 findet die Suche eine Karte auch über den Druckcode (Yu-Gi-Oh) oder Set-Kürzel und Nummer (Magic), und oben steht, wie viele Karten noch ohne Preis sind. Seit 1.29.7 stehen die Proxys oben in einer eigenen Zeile, sodass der Titel eines Filters („Wert der gezeigten Karten“) auf dem iPhone nicht mehr abgeschnitten wird; in einem gewählten Ordner nennen die Zeilen seinen Namen nicht noch einmal; die Seite „Wert“ und das Blatt „Exportieren“ sagen, dass Proxys nicht mitzählen; und liegt ein Yu-Gi-Oh-Druck in zwei Cardmarket-Versionen in der Bibliothek, nennt das Kartenblatt in jeder Zeile die Version („Version 1 von 2“) und zählt beide. Suche auf Deutsch und Englisch, beide Namen an
  jeder Karte, als Liste oder als Album, sortiert nach neuesten, Name oder
  Wert. Importieren: Kartenliste als Text einfügen, eine CSV-Datei aus
  ManaBox, Dragon Shield oder Delver Lens öffnen oder eine aus Deckfux
  geteilte Sammlung öffnen; bei CSV kommen Ordner, Zustand, Sprache
  und Foil mit, und vor dem Übernehmen zeigt die App, was in der Datei
  steht. Seit 1.29.5 zeigt auch eine eingefügte Liste vorher, was nicht
  gefunden wurde, ein Set in Klammern („1 Plains (ZEN)“) legt die Version
  fest, und beides lässt sich mit „Rückgängig“ zurücknehmen. Exportieren: als Text in drei Formaten kopieren oder als CSV-Datei
  für ManaBox oder Dragon Shield. Die Spalten folgen der Anleitung von
  ManaBox und frei einsehbaren Lesern der beiden anderen Apps; mit
  Exportdateien aus den Apps selbst ist das nicht geprüft.
  Ordner als Lagerort (jeder Eintrag liegt in höchstens einem; einzelne
  Exemplare oder die ganze Auswahl verschieben). Filterblatt mit Wert von/bis,
  Set, Seltenheit, Zustand, Sprache und Foil; aktive Filter
  stehen als Chips unter der Filterzeile. Seit 1.29.5 wählt man Sets aus
  einer Liste mit Suche (auch mehrere), und „Version ungeprüft“ zeigt alle
  Karten, deren Version noch offen ist.
  Karteneigenschaften im Filterblatt (seit 1.26.0): Spielwahl oben (nur bei
  mehr als einem Spiel, gekoppelt an die Spiel-Chips der Bibliothek), darunter
  nur die Eigenschaften dieses Spiels. Innerhalb einer Eigenschaft gilt
  „oder“, zwischen Eigenschaften „und“. Untertyp, Schlüsselwort, Typ, Archetyp,
  Link-Wert und Pendelbereich öffnen eine Liste mit Suche und Kartenzahl;
  Stärke, Widerstandskraft, ATK und DEF nehmen einen Bereich von/bis. Die
  Angaben kommen mit den Kartendaten (Scryfall, YGOPRODeck); was auf dem Gerät
  fehlt, fragt das Blatt beim Öffnen einmal nach und merkt es sich. Magic:
  Untertypen und Schlüsselwörter stehen auf Englisch, die Quelle nennt sie
  nicht auf Deutsch; Farbe meint die Farbidentität. Ein Spielstein zählt über
  seinen Druck als Spielstein, auch wenn eine Karte gleichen Namens existiert.
  Seit 1.26.1: Die Eigenschaften der Karte stehen vor Wert, Set und
  Seltenheit. Jeder Abschnitt zählt nur die Karten, die zur Wahl in den
  Abschnitten darüber passen; was über dem angetippten Chip steht, ändert sich
  nicht. Farben: ohne Zusatz „oder“; mit „Mehrfarbig“ genau die gewählten
  Farben, bei nur einer gewählten Farbe alle mehrfarbigen Karten mit ihr; mit
  „Einfarbig“ genau eine der gewählten Farben; „Farblos“ kommt immer dazu.
  Ergebnis und „Zurücksetzen“ stehen fest unter der Überschrift, auch in den
  Listen und Bereichen.
  Mehrfachauswahl (seit 1.24.0) per langem Druck oder „Auswählen“ im Menü,
  in Liste und Album; eine Karte mit mehreren Versionen wählt alle. Die
  Auswahl bleibt, wenn sich Suche oder Filter ändern, und auch, wenn im
  Hintergrund neue Preise ankommen. „Ordner“ öffnet das Ordnerblatt und
  verschiebt alle gewählten Karten. „Bearbeiten“ zeigt dieselben Zeilen wie
  das Blatt einer Karte (Zustand, Sprache, Foil nur für Magic, Seltenheit nur
  für Yu-Gi-Oh, Proxy, Einkaufspreis je Karte); „Verschieden“ steht, wo sich
  die Karten unterscheiden. Jede Änderung gilt sofort für alle; Einträge, die
  danach gleich sind, gehen ineinander auf. „Mehr“: „Ins Deck legen“ (seit
  1.25.0) zeigt die Decks des Spiels und daneben, wie viele Karten dazukämen,
  dazu „Neues Deck“. Das Deck bekommt von jeder gewählten Karte so viele, wie
  ihm bis zur gewählten Zahl fehlen: Stehen von vier gewählten schon zwei auf
  der Liste, kommen zwei dazu, und dieselbe Auswahl ein zweites Mal verdoppelt
  nichts. Was dazukommt, trägt die Version der gewählten Karte und steht im
  Hauptdeck (bei Yu-Gi-Oh im Main oder Extra Deck, je nach Karte). „Zum
  Verkauf vormerken“ merkt alle freien Exemplare vor (Proxys nie), „Teilen“ schreibt nur die
  gewählten Karten in die Datei (Teil „Auswahl“, ohne Proxys), „Exportieren“
  kopiert sie als Text oder schreibt die CSV-Datei, „Entfernen“ fragt vorher
  nach.
- **Wert** (Tippen auf den Wert oben in der Bibliothek): Wertverlauf über 7
  Tage, 30 Tage, ein Jahr oder alles, je Spiel wählbar; ein Finger auf der
  Linie zeigt Datum und Wert des Tages. Gewinner und Verlierer: Preis je
  Karte zu Beginn des Zeitraums und heute, mal Stückzahl. Gewinn und Verlust
  seit Kauf für Karten mit Einkaufspreis, als Summe und je Karte; im Blatt
  der Karte steht er beim Einkaufspreis. Die App schreibt den Wert der
  Sammlung und die Preise der eigenen Karten täglich auf dem Gerät mit (die
  Preisdatei von Cardmarket kennt nur den Stand von heute); ältere Preise je
  Karte bleiben für 40 Tage täglich, danach einmal im Monat.
- **Preisverlauf** (Zeile im Blatt einer Karte der Bibliothek, und im Blatt
  eines Preisalarms unter dem Preis von heute): der Preis dieser Version als
  Linie, mit der Änderung im Zeitraum; ein Finger auf der Linie zeigt Tag und
  Preis. Die Zeile nennt die Änderung der letzten 30 Tage. Mitgeschrieben
  werden eigene Karten und Karten mit Preisalarm, auch ohne Besitz; der
  Verlauf beginnt mit dem ersten Tag, an dem die App den Preis kennt, am
  ersten Tag steht dort ein Hinweis statt einer Linie. Reicht er weiter als
  eine Woche zurück, lässt sich der Zeitraum wählen.
- **Decks:** nach Spiel, Ordner, Format und (bei Magic) enthaltenen Farben
  filterbar, Suche über Deck- und Kartennamen. Ordner für Decks (jedes Deck
  liegt in höchstens einem): Der Chip „Ordner“ öffnet das Blatt zum Filtern,
  Anlegen, Umbenennen und Löschen; ein langer Druck auf ein Deck oder „In
  Ordner legen“ im Menü des Decks legt es hinein. Ein neues Deck landet im
  Ordner, den man gerade ansieht. Die Sicherung nimmt die Ordner mit. Neues Deck auf eigener Seite, Listen aus
  Arena, Moxfield, Archidekt und MTGO einfügen (Set-Kürzel und Markierungen
  fallen weg). Karten suchen mit Bild, Set, Seltenheit (Magic) und Preis,
  Version festlegen oder offen lassen, Abgleich mit der Bibliothek („4 von 6
  da · 2 fehlen“; seit 1.21.7 zählt dieselbe Karte in einem anderen Druck
  oder Artwork mit, die Zeile sagt dann „andere Version“), Preis je Karte.
  Seit 1.27.0 nennt die Versionswahl zuerst, was du hast („Aus deiner
  Bibliothek“ mit Stückzahl, Seltenheit, Zustand, Sprache und Ordner), danach
  die übrigen Versionen. Das Blatt einer Deckkarte zeigt unter „Aus der
  Bibliothek“ die Exemplare, aus denen sich die Zeile bedient; Antippen
  öffnet das Blatt der Bibliothek, und was du dort änderst (Seltenheit,
  Zustand, Sprache, Ordner …), gilt im Deck und in der Bibliothek, weil es
  dasselbe Exemplar ist. Die Deckzeile nennt bei Yu-Gi-Oh die Seltenheit
  dieser Exemplare. Karten, die du nicht hast, stellst du wie bisher über
  „Version wählen“ ein. Seit 1.29.7 stehen in der Deckzeile Druckcode und
  Seltenheit vor dem Set-Namen, damit ein langer Set-Name sie nicht
  abschneidet; „ohne Preis“ im Kopf des Decks zählt Karten statt Zeilen, und
  in der Statistik ist der Balken für Weiß im hellen Design gut zu sehen. „Als Proxy spielen“
  je Zeile (seit 1.22.1 ein Schalter für Deck und Bibliothek: Fehlt die
  Karte, gilt er nur im Deck; liegt sie in der Bibliothek, wird das Exemplar
  dort zum Proxy, bei mehreren fragt die App welches);
  „Kopieren“ klappt auf und kopiert die Wants, die Proxys oder die ganze
  Liste, oder merkt Fehlendes zum Kauf vor. Seit 1.29.3 sagt die Zeile, wenn
  die fehlende Karte schon im Einkauf steht („fehlt · im Einkauf“), und
  vorgemerkt wird nur, was dort noch nicht steht; „Aus dem Deck entfernen“
  lässt sich mit „Rückgängig“ zurücknehmen; liegt die festgelegte Version in
  einer anderen Sprache in der Bibliothek (MP24-EN025 statt MP24-DE025),
  nennt die Zeile den Code dieses Exemplars.
- **Lebenspunkte** (Symbol oben im Reiter Decks, oder dasselbe Symbol oben
  in einem Deck, dann gleich im Format des Decks): Über den Feldern steht,
  was gezählt wird, und lässt sich dort ändern: das Spiel (Magic oder
  Yu-Gi-Oh, jedes behält seinen Stand), das Format und bei Magic die Zahl
  der Spieler. Ein anderes Format beginnt ein neues Spiel (Klassisch 20
  Leben, EDH 40, Brawl 25 zu zweit und 30 ab drei Spielern); mehr oder
  weniger Spieler ändern das laufende Spiel nicht, es geht der Spieler auf
  dem letzten Platz. Ein Tippen auf den Namen eines Spielers ändert ihn
  und seine Farbe. Jedes Feld trägt die Farbe seines Spielers (acht stehen
  zur Wahl). Zum Spielstart lost der Zähler sie aus, und zwar so, dass sie
  möglichst verschieden sind: zu zweit die beiden, die sich auf dem Farbkreis
  gegenüberliegen. Eine selbst gewählte Farbe bleibt wie der Name über ein
  neues Spiel hinweg auf dem Platz, eine geloste wird neu gelost; wählt man
  die Farbe eines Mitspielers, tauschen die beiden.
  Magic: zwei bis sechs Spieler, die Felder sind zu den Spielern hin gedreht.
  Tippen links oder rechts ändert das Leben um 1, Halten um 10. „Marken“
  unter der Zahl öffnet das Blatt des Spielers: Gift (ab 10 verloren),
  Energie, Erfahrung, Verstrahlung, in EDH und Brawl die Commander-Steuer und
  in EDH der Commander-Schaden je Mitspieler, jeder mit dem Punkt in seiner
  Farbe (zieht zugleich Leben ab, ab 21 durch denselben Commander verloren). „Neues Spiel“ im Menü beginnt von
  vorn, auf Wunsch mit eigenem Startleben. Yu-Gi-Oh: Betrag eintippen, dann
  beim Spieler abziehen, dazuzählen oder die Life Points halbieren; Duell mit
  8000, Speed Duel mit 4000 Life Points. Für beide: Würfel, Münze und das
  Los, wer beginnt (bei Magic auch ein W20, bei Yu-Gi-Oh ein freier Zähler
  für Zählmarken), Verlauf und Rückgängig. Der Stand bleibt beim Schließen
  der App erhalten, der Bildschirm bleibt an, solange der Zähler offen ist
  (seit 1.33.0 setzt die App den Schalter dafür alle acht Sekunden neu, im
  Zähler wie im Scan).
  Der Zähler sagt nur an, wer verloren hat, und zählt weiter.
- **Formate:** Magic (Standard, Pioneer, Modern, Legacy, Vintage, Pauper,
  EDH, Brawl, Limited) und Yu-Gi-Oh (Advanced, Traditional, Speed Duel, GOAT,
  Edison). Die App warnt bei Größe, Anzahl je Karte und nicht erlaubten
  Karten (Scryfall, TCG-Liste von YGOPRODeck), sie verbietet nichts.
- **EDH:** Commander wählen (Suche bei Scryfall mit `is:commander`, Vorschläge
  aus dem Deck, bis zu zwei für Partner), er ist das Bild der Deck-Kachel.
  Bracket 1 bis 5 je Deck; die App empfiehlt ein Bracket nach den Regeln von
  Wizards: Game Changer (Liste von Scryfall), Massen-Landzerstörung,
  Extrazüge und Zwei-Karten-Combos (Commander Spellbook).
- **Handel:** Verkauf (vorgemerkt, verkauft, zu verschicken, verschickt,
  angekommen) und Einkauf (vorgemerkt, bestellt, unterwegs, angekommen). Die
  App kauft und verkauft nicht selbst, der Status wird von Hand gepflegt.
  Mehrfachauswahl per langem Druck: Unten stehen „Status setzen“ (ein Blatt
  mit den Stationen), „Kopieren“ und „Löschen“ für alle gewählten Einträge.
  Die Einkaufsliste lässt sich für die Wants bei Cardmarket kopieren (je
  Spiel, auf Wunsch mit Set, in Blöcken zu 150 Zeilen). Die Zeile mit den
  Stationen steht seit 1.29.3 erst da, wenn mehr als eine belegt ist, und
  das Blatt eines Verkaufs nennt die Decks, in denen die Karte steht. Seit
  1.29.4 steht bei einer Vormerkung der Trend von heute neben dem
  eingetragenen Preis, wenn beide abweichen; „Löschen“ im Blatt fragt nach;
  eine Vormerkung aus der Bibliothek führt nie mehr Karten, als dort liegen,
  und geht mit, wenn die Karte die Bibliothek verlässt; für die Wants zählt
  nur, was noch vorgemerkt ist. Seit 1.32.0 zeigt die Suche im Handel ihre
  Treffer beim Tippen, ab dem zweiten Zeichen und in einem Feld direkt unter
  der Suche, höchstens acht. Unter „Verkauf“ sind es die Exemplare der
  Bibliothek mit Set, Zustand, Sprache und Preis, gefunden unter dem
  englischen und dem deutschen Namen (die Zeile nennt den Namen, zu dem
  die Eingabe passt), ohne Proxys; das Plus oder ein Tippen
  auf die Zeile merkt ein Exemplar vor, die Zeile sagt danach „1 von 2 frei“
  oder „vorgemerkt“. Unter „Einkauf“ sind es die Karten aus den Kartendaten
  auf dem Gerät, mit deutschem Namen, Spiel und „besitzt 2“; ein Tippen
  führt zu den Versionen mit Bild und Preis. Passt nichts, steht das da. Die
  letzte Zeile öffnet wie bisher die Suche in allen Karten. Solange getippt
  wird, weicht die Leiste am unteren Rand den Treffern.
- **Verkaufsvorschlag** (Knopf unten im Handel unter „Verkauf“): alle
  Exemplare der Bibliothek, die einzeln mindestens den gewählten Betrag wert
  sind (1, 5, 10, 20, 50 € oder ein eigener Betrag; Vorgabe 5 €),
  die größte Summe zuerst (seit 1.29.3; vorher nach dem Wert eines
  Exemplars, während die Zeile die Summe zeigt). Maßgeblich ist der Preis von Cardmarket in der gewählten
  Preisart (Vorgabe Trend, siehe „Einstellungen, Cardmarket-Preise“), bei Foil
  der Foil-Preis. Ein Tipp auf eine Karte wählt sie aus, ein zweiter nimmt
  sie wieder weg; der Knopf unten merkt die Auswahl mit diesem Preis
  zum Verkauf vor („3 Karten vormerken“), ohne Auswahl alle freien Karten
  („Alle vormerken“), beides mit „Rückgängig“ im Handel. „Liste kopieren“
  oder „Auswahl kopieren“ gibt Anzahl und Name, auf Wunsch mit Set. Karten, die eines der Decks braucht,
  stehen getrennt unter „In deinen Decks“ und gehören nicht zu „Alle
  vormerken“: Jedes Deck nimmt sich erst seine festgelegten Versionen, dann
  die günstigsten Exemplare, sodass eine teure Zweitversion frei bleibt.
  Schon Vorgemerktes fehlt im Vorschlag. Eingestellt wird danach von Hand:
  im Handel den Eintrag antippen und „Auf Cardmarket einstellen“ wählen.
- **Preisalarm** (Glocke oben im Handel, oder die Zeile „Preisalarm“ im Blatt
  einer Karte der Bibliothek): ein Wunschpreis je Karte, auch für Karten, die
  man nicht besitzt (über die Suche). Liegt der Wunschpreis über dem Preis
  von heute, meldet sich Deckfux, wenn der Preis so weit steigt, sonst wenn
  er so weit fällt. Maßgeblich ist der Preis von Cardmarket in der gewählten
  Preisart (Vorgabe Trend; bei Magic in Foil der Foil-Preis), den Cardmarket
  einmal am Tag erneuert. Ein
  erreichter Alarm steht unter „Erreicht“, bis man ihn neu stellt oder
  löscht; ein Punkt am Tab Handel und an der Glocke zeigt, was noch
  ungesehen ist. Nach Mitteilungen fragt die App erst, wenn man den ersten
  Alarm stellt. Ist die App zu, prüft das Handy im Hintergrund und schickt
  eine Mitteilung: unter Android etwa alle vier Stunden, am iPhone dann,
  wenn iOS es zulässt (nicht, wenn die App im App-Umschalter beendet wurde
  oder die Hintergrundaktualisierung aus ist). Ohne eigenen Server gibt es
  dafür keine Garantie; spätestens beim nächsten Öffnen meldet sich Deckfux.
  Die Prüfung läuft nur, solange ein Alarm wartet. Alarme eines
  ausgeblendeten Spiels bleiben still. Alarme sind Teil der Sicherung.
- **Sammlung teilen** (Bibliothek, Menü): eine HTML-Datei über WhatsApp, Mail
  und Co., wahlweise alles, nur ein Spiel oder einzelne Ordner. Die
  Kartenbilder stecken klein in der Datei selbst, deshalb zeigen sie auch
  Vorschauen, die weder Bilder aus dem Netz noch Skripte laden (gesehen in
  der Dateien-App des iPhone-Simulators und im HTML-Betrachter von Android);
  ein Tipp aufs Bild holt das große. Wo Skripte laufen, im Browser und in
  manchen Betrachtern am Handy, sucht man darin, wählt Karten aus und kopiert
  sie als Liste. Deckfux liest dieselbe Datei als eigene Sammlung zum
  Ansehen ein („Geteilte Sammlungen“ oder direkt aus Dateien,
  WhatsApp und Mail über „Teilen“ bzw. „Öffnen mit“), getrennt von der
  eigenen, mit dem Filter „Fehlt in meinen Decks“ und „Was meinen Decks
  fehlt, auswählen“. Einkaufspreise und Proxys stehen nicht in der Datei,
  kein Server (`lib/share/`).
- **Geteilte Sammlung übernehmen** (seit 1.24.0, für gemeinsames Scannen):
  Knopf oben in der geöffneten Sammlung, oder Bibliothek, Menü,
  „Importieren“, „Geteilte Sammlung öffnen“. Vor dem Übernehmen steht eine
  Rückfrage mit Kartenzahl und Ordner als Ziel; ohne ihren Knopf ändert sich
  nichts. Gleiche Karten zählt die Bibliothek zusammen, die eigenen bleiben.
  Zustand, Sprache, Foil, Seltenheit (Yu-Gi-Oh) und „Version ungeprüft“
  kommen mit; Preise stammen aus den eigenen Preisdaten. Deckfux merkt sich
  je Person und Teil, welcher Stand übernommen ist: Derselbe Stand noch
  einmal bringt eine Warnung, bei einem neueren ist „Nur was neu ist“
  vorgewählt. Karten eines abgewählten Spiels bleiben draußen. Nach dem
  Übernehmen steht unten „Rückgängig“. Dateien aus Versionen vor 1.24.0
  lassen sich genauso übernehmen, nennen aber weder Seltenheit noch
  „ungeprüft“. Seit 1.29.4 erkennt „Nur was neu ist“ eine Karte wieder,
  deren Version oder Seltenheit der andere inzwischen nachgetragen hat
  (vorher lag sie danach doppelt in der Bibliothek), jede geteilte Auswahl
  ist eine eigene Sammlung, und „Fehlt dir“ nennt, was schon im Einkauf
  steht.
- **Cardmarket:** eingebettete Seite mit dem eigenen Konto, Sprung zur
  Produktseite, zur Suche und zu den Wants.
- **Einstellungen** (Zahnrad oben rechts): Sprache, Spiele (Magic, Yu-Gi-Oh
  oder beide; Umschalter, Filter, Kartendaten und Preise richten sich danach.
  Karten, Decks und Handel eines abgewählten Spiels sind ausgeblendet und
  zählen nicht mit, ein Schalter zeigt sie wieder; gelöscht wird nichts),
  Darstellung hell, dunkel oder wie
  das Gerät, Kartendaten und Preise laden und aktuell halten, entweder alles
  in einem Zug („Alle Kartendaten laden“, danach „Alle Kartendaten
  aktualisieren“) oder je Spiel und Sprache einzeln. Während des Ladens
  bleibt der Bildschirm an. Sicherung als Datei (Bibliothek, Decks, Handel,
  Preisalarme, Verläufe und Einstellungen).
- **Einstellungen, Cardmarket-Preise:** oben die Wahl „Preis einer Karte“
  (seit 1.34.0): „Trend“ (Vorgabe: was die Karte bei Cardmarket zuletzt etwa
  kostete) oder „Niedrigster Preis“ (das günstigste Angebot dort, gleich in
  welchem Zustand; Cardmarket nennt ihn „ab“). Die Wahl gilt sofort und
  überall, wo die App einen Preis zeigt oder summiert: Wert der Bibliothek
  und der Decks, Sortierung und Filter nach Wert, Verkaufsvorschlag,
  vorgemerkte Preise im Handel, Preisalarm (auch die Prüfung im
  Hintergrund), Scan-Ergebnis und geteilte Sammlung. Nennt Cardmarket für
  eine Karte keinen niedrigsten Preis, gilt für sie weiter der Trend, damit
  sie ihren Preis nicht verliert. Im Scan-Ergebnis steht der andere Preis
  klein daneben („ab 1,50 €“ neben dem Trend, „Trend 2,00 €“ neben dem
  niedrigsten). Der Verlauf schreibt seit 1.34.0 beide Preise je Tag mit;
  mit „Niedrigster Preis“ beginnt die Linie auf der Seite „Wert“ und im
  Preisverlauf einer Karte deshalb am ersten Tag, an dem er mitgeschrieben
  wurde, statt vom Trend der Vortage abzustürzen. Darunter stehen wie
  bisher die Preisstände je Spiel mit „Aktualisieren“.
- **Einstellungen, Scan:** alles, was der Scan an Schaltern hat, an einem
  Ort, jeder Schalter mit einer kurzen Zeile statt langer Erklärung (seit
  1.21.0): „Nach dem Scan“ mit „Sofort übernehmen“ (sicher erkannte Karten
  ohne Rückfrage; derselbe Schalter wie der Doppelhaken im Scan, bis 1.20.1
  „Automatik“ genannt), darunter seit 1.22.2 „Keine Rückfragen“ (auch
  unsichere Karten, die wahrscheinlichste), „Foil abfragen“ und „Seltenheit abfragen“; „Mehrere
  Karten“ mit dem Schalter dafür (seit 1.21.3 aus), Selbst auslösen, Fokusreihe und voller Auflösung; „Kamera“ mit
  Auto-Zoom, Autofokus, automatischer Helligkeit, Lesbarkeit automatisch und
  Kamera in 4K; ganz oben seit 1.29.1 „Akku sparen“; dazu das Scan-Protokoll. Die Regler selbst stehen
  weiter im Scan unter dem Kamera-Symbol, die Kartenbilder in der Übersicht
  der Einstellungen.
- **Einstellungen, Kartenbilder:** Vorgabe ist „bei Bedarf“: Ein Bild kommt
  erst, wenn die Karte gescannt oder angezeigt wird. Vorab laden lassen sich
  alle Bilder eines Spiels (Magic rund 1,5 GB, mit deutschen Drucken rund
  2,2 GB; Yu-Gi-Oh rund 420 MB, Stand 08.12.2026) oder einzelne Sets, die
  eine Suche nach Name oder Kürzel findet. Welche Sets es gibt, liest die
  App aus den Kartendaten auf dem Gerät. Der Download läuft, solange die App
  offen ist, lässt sich anhalten und macht dort weiter, wo er war; mit „Nur
  im WLAN laden“ (Vorgabe) wartet er ohne WLAN. Rücksicht auf die Quellen:
  Yu-Gi-Oh-Bilder vorab höchstens fünf pro Sekunde, Magic-Bilder vier Abrufe
  zugleich. Dieselbe Bremse gilt für Bilder, die erst beim Anzeigen oder
  beim Motiv-Vergleich im Scan geladen werden: zusammen nie mehr als zehn
  Yu-Gi-Oh-Bilder pro Sekunde und acht Magic-Bilder zugleich, was gerade zu
  sehen ist, zuerst (`lib/core/host_gate.dart`). Kartendaten fragt die App
  bei Scryfall höchstens zweimal pro Sekunde ab, bei YGOPRODeck höchstens
  achtmal (`lib/data/api_client.dart`). Antwortet ein Server mit 429 („zu
  viele Abrufe“), fragt die App ihn nicht mehr, bis die Pause um ist
  (Scryfall 30 Sekunden, YGOPRODeck eine Stunde, bei Wiederholung doppelt
  so lang), auch nicht für einzelne Bilder oder Kartendaten, nicht für
  Abrufe, die schon warteten, und nicht nach einem Neustart
  (`lib/data/image_download.dart`, `lib/core/host_pause.dart`).
- **Über Deckfux, Datenverkehr:** jede Verbindung der App mit Ziel,
  Zeitpunkt und Inhalt, Server für Server. Ein Test vergleicht die Liste
  mit den Adressen im Code (`lib/settings/network_info.dart`,
  `test/network_info_test.dart`). Jeder Abruf nennt die Kennung
  „Deckfux/Version“.

## Aufbau

- `lib/scan/` Kamera mit Kartenrahmen, Texterkennung (ML Kit), Abstimmung
  über mehrere Bilder, Bildabgleich, Bibliothek (`scan_session.dart`)
- `lib/data/` Zuordnung zur Karte (`magic_resolver.dart`, `ygo_resolver.dart`),
  Kartendaten und Preise in SQLite, Kartensuche für den Deckbau
- `lib/library/` Bibliothek, Wertverlauf (`value_history.dart`), die
  Seite „Wert“ (`value_screen.dart`, `value_chart.dart`) und der Preisverlauf
  einer Karte (`price_history.dart`)
- `lib/trade/` Decks, Formate (`deck_formats.dart`), EDH-Brackets
  (`edh_brackets.dart`), Commander (`commander_picker.dart`), Verkauf und
  Einkauf, Verkaufsvorschlag (`sell_suggestions.dart`,
  `sell_suggestions_screen.dart`)
- `lib/play/` Zähler für Lebenspunkte: Regeln, Stand und Verlauf
  (`life_game.dart`), Seite (`life_counter_screen.dart`) und Blätter
  (`life_sheets.dart`)
- `lib/alerts/` Preisalarm: Alarme (`price_alerts.dart`), Prüfung der Preise
  ohne die App (`alert_check.dart`), Mitteilungen und Hintergrundlauf
  (`alert_service.dart`), Seite und Blatt (`alerts_screen.dart`,
  `alert_sheet.dart`)
- `lib/share/` Sammlung teilen
- `lib/cardmarket/` eingebettete Cardmarket-Seite
- `lib/settings/` Einstellungen
- `lib/core/` Aussehen (`app_theme.dart`, `foil.dart`), Kartenbild, Einstellungen,
  Sprache (`language.dart`)
- `assets_src/` Quellen von App-Symbol und Startbild

## Aussehen, Name und Symbol

Farben, Schrift, Abstände und Ecken stehen in `lib/core/app_theme.dart`
und gelten für alle Seiten:

- Farben mit fester Bedeutung: Filzgrün für alles, was man antippen kann oder
  was ausgewählt und sicher ist; Bernstein für das, was offen ist (unsichere
  Erkennung, ungeprüfte Version, fehlende Deckkarten); Rot nur für Fehler.
  Beträge in der Textfarbe, kräftig. Keine Verläufe, keine Schatten.
- Schrift: Zilla Slab (`assets/fonts`, SIL Open Font License) nur in
  Seitentiteln und beim Wert der Sammlung, alles andere in der Schrift des
  Systems.
- Abstände 4, 8, 12, 16, 24 (`Space`), Rand der Seiten 16. Ein Eckenradius
  von 12 für Knöpfe, Felder, Karten und Kacheln, 20 für Blätter und Dialoge
  (`Corner`). Knöpfe 44 hoch: gefüllt für die Hauptaktion, umrandet für
  alles daneben.
- Schilder (`Tag` in `lib/core/foil.dart`) für Stückzahl, Foil und Offenes.
- Einstellungen und alle Blätter von unten als Gruppenliste
  (`lib/core/grouped.dart`): leise Überschrift, helle Fläche mit Zeilen,
  Beschriftung links, Wert oder Schalter rechts, Befehle als Zeilen in
  Grün (Löschen in Rot). Schalter in der Art der Plattform. Die Tab-Leiste
  zeigt das gewählte Ziel nur über die Farbe.
- Einstellungen: erst eine Übersicht mit Kategorien (Darstellung, Scan,
  Kartendaten, Kartenbilder, Preise, Sicherung, Über), jede mit eigener
  Seite. Protokoll und Halter stehen unter Scan.
- Bibliothek: Dieselbe Karte in mehreren Versionen oder Drucken steht als
  ein Eintrag; sein Blatt listet die Versionen mit Stückzahl und Wert, und
  „Weitere Version/Weiteren Druck hinzufügen“ trägt eine neue ein.
- Yu-Gi-Oh und Magic haben eigene Zeilen: Magic Version (Set und Nummer) und
  Foil, Yu-Gi-Oh den Druck und die Seltenheit (von Hand), kein Foil.

Der Scan ist immer dunkel.

Der Name steht an drei Stellen: `appName` in `lib/core/app_theme.dart`,
`android:label` in `android/app/src/main/AndroidManifest.xml` und
`CFBundleDisplayName` in `ios/Runner/Info.plist`. Die Kennungen der App
(Android `com.stovecode.tcg_collector`, iOS `com.stovecode.tcgCollector`)
bleiben, sonst gingen die Daten auf dem Gerät verloren.

Der Fuchs entsteht aus `assets_src/fuchs.py` (schreibt die SVG-Dateien),
`sh assets_src/build_icons.sh` baut daraus alle Größen für iOS und Android
und das Bild für leere Listen (`assets/fuchs.png`).

## Wann der Scan ohne Rückfrage übernimmt

Eine Karte gilt als sicher erkannt, wenn zwei unabhängige Belege zu genau
einer Version führen:

- Magic: Set und Nummer plus der Name (englisch, oder deutsch aus den
  Sprachdaten), oder Name, Nummer und Gesamtzahl. Bei doppelseitigen und
  Abenteuer-Karten genügt der Name der gelesenen Seite. Das Set-Kürzel muss
  dafür nicht mehrmals gleich ankommen (seit 1.23.1): Führt genau eines der
  gelesenen Kürzel mit Nummer und Titel zu einem Druck, gilt es. Passen zwei
  gelesene Kürzel, entscheidet keines.
- Yu-Gi-Oh: Kartencode plus Druckcode, oder Druckcode plus Name, und das Set
  führt genau ein Cardmarket-Produkt. Ohne gelesenen Druckcode nur, wenn es
  die Karte überhaupt nur in einem Set gibt (Stoves Vorgabe vom 02.12.2026):
  dann Kartencode plus Titel (kleine Lesefehler erlaubt, auch nur sein
  Anfang wie „KEWL-EMPFANG“) oder plus ein Bruchstück wie „DE009“ aus
  MAMS-DE009, oder seit 1.16.0 der Titel allein, wenn er wörtlich so in den
  Daten steht. Der
  Druckcode ist sehr klein. Kennt der Kartencode die Karte, genügt deshalb ein
  einziges Bild mit dem Code oder eine Zeile, die mit dem Set-Kürzel eines
  Drucks dieser Karte beginnt und deren Ziffern zu dessen Nummer passen
  („MAMS O6“ für MAMS-DE016). Die Sprache kommt dann aus dem Kartentext.
- Führt nur eine Kennung zu genau einer Version, zählt ein deutlich passendes
  Motiv im Kamerabild als zweiter Beleg (`lib/scan/art_decision.dart`): bei
  Yu-Gi-Oh der Druckcode allein, bei Magic Set und Nummer einer deutschen
  Karte ohne deutsche Sprachdaten, oder der Name einer Karte, die überhaupt
  nur einen Druck hat.
- Yu-Gi-Oh, seit 1.22.2: Führt nur der Druckcode zu genau einer Version,
  zählt auch der gelesene Kartentext als zweiter Beleg
  (`lib/data/ygo_texts.dart`). Jedes gelesene Wort im Textfeld wiegt nach
  seiner Seltenheit in allen Kartentexten; die Karte braucht mindestens 6
  passende Wörter, Gewicht 25 und 1,25-mal so viel wie jede andere Karte, die
  ihre seltensten gelesenen Wörter enthält. Standardsätze wie „Du kannst
  diese Karte in dem Spielzug aktivieren …“ zählen so kaum.
- Bei Magic wird ein sicheres Ergebnis mit dem Bild gegengeprüft: Zeigt das
  Bild ein anderes Motiv, fragt die App nach.
- Yu-Gi-Oh, seit 1.16.1: Führt der Druckcode zu einer Karte, der Titel aber
  klar zu einer anderen (kein ähnlicher Name, kein Anfang davon), ist der
  Code verlesen. Der Titel gilt, der Code zählt nur noch als verlesene Zeile,
  und die App fragt nach.
- Zeichen, die sich im Druckcode gleichen (O und 0, S und 5, I und 1, B und
  8), gelten als gelesen, nicht als verlesen: „RAOS-DE018“ ist RA05-DE018.
  Seit 1.17.0 auch bei Karten mit mehreren Drucken (davor fragte die App dort
  seit 1.14 nach).
- Im Schwenk (seit 1.17.0, Magic seit 1.18.0) gilt ein gelesener Druck nur, wenn er belegt ist
  (sicher oder Versionen genau eines Drucks), alle Bilder denselben Druck
  zeigten und keine andere Karte der Seite dieselbe sein könnte. Sonst rückt
  er in der Auswahl nur nach vorn.

Immer eine Auswahl bleiben:

- Yu-Gi-Oh zeigt keine Seltenheit: Sie steht nicht auf der Karte, und welches
  Cardmarket-Produkt welche Seltenheit ist, steht nur auf der Webseite von
  Cardmarket, in keiner Datei. Führt Cardmarket in einem Druck mehrere
  Produkte, gilt das günstigste; sein Preis ist der Wert der Karte. Mit der
  Einstellung „Seltenheit abfragen“ (Scan, Yu-Gi-Oh; Vorgabe aus) stehen
  alle Versionen zur Wahl, nach Preis geordnet, als „Cardmarket-Version n
  von N“, ohne Namen der Seltenheit.
- Fassungen mit derselben gedruckten Nummer: Prerelease- und Promo-Pack-Karten
  (nur ein Stempel im Bild unterscheidet sie), The List, Mystery Booster.
- Nachdrucke mit gleichem Motiv, wenn die Nummer nicht lesbar ist. Das
  gelesene Copyright-Jahr engt die Auswahl ein, macht aber keinen Druck sicher.
- Karten in anderen Sprachen als Deutsch und Englisch, wenn der Titel nicht
  gegenzuprüfen ist.

## Wie der Scan die Karte findet

Titel, Typzeile, Angriffswerte und Fußzeile stehen auf jeder Karte an festen
Stellen. `lib/scan/card_finder.dart` sucht in den gelesenen Zeilen nach
solchen Paaren (Titel oben, eine erkennbare Zeile weiter unten), rechnet
daraus Lage und Größe der Karte und verwirft, was nicht passt (Text über dem
Titel, Text im Bild der Karte, abweichende Größe). Der Einzelscan liest die
Karte damit dort, wo sie liegt (`CardTrack`), nicht nur im Rahmen. Gemessen
im iPhone-Simulator an 128 Bildern (16 Testfotos in acht Lagen, Full HD):
Name richtig 91 statt 54, Kennung richtig 75 statt 67, Zeit je Bild
unverändert (`integration_test/tempo_test.dart` mit `LAGEN=true`, mit und
ohne `SPUR=true`).

Das Foto mit mehreren Karten (`lib/scan/multi_scan.dart`) liest erst das
ganze Foto, findet daran die Karten und liest dann jede aus ihrem eigenen,
vergrößerten Ausschnitt noch einmal, den unteren Teil mit der kleinen
Schrift ein drittes Mal. Jede Karte wird nachgeschlagen wie im Einzelscan,
mit Bildvergleich; ohne Rückfrage übernommen wird nur, was zwei unabhängige
Belege hat. An zehn zusammengesetzten Testfotos mit 4 bis 16 Karten
(`integration_test/mehrfach_test.dart`) wurde keine Karte falsch übernommen;
bei neun Karten im Foto mit 12 Megapixeln waren 5 bis 6 ohne Rückfrage
richtig, die übrigen standen zur Auswahl.

## Wie der Scan die kleine Schrift liest

Sammlernummer, Druckcode und Kartencode sind auf der Karte unter einem
Millimeter hoch. Die Texterkennung (ML Kit) braucht dafür mindestens 16
Bildpunkte Schrifthöhe, im Full-HD-Bild kommen nur 9 bis 11 an. Darum:

- Die Kamera läuft auf dem iPhone mit doppelter Auflösung (4K, 20 Bilder
  pro Sekunde; Schalter „Kleine Schrift genauer lesen“ in den
  Einstellungen). Der erste Lesedurchgang bekommt das Bild halbiert und
  bleibt so schnell wie vorher (`TextRecognitionService.halveBgra`).
- Ein zweiter Durchgang liest den unteren Teil der Karte als Ausschnitt in
  voller Auflösung (`lib/scan/fine_print.dart`). Was er liest, geht dem
  ersten Durchgang vor.
- Bei einer neuen Karte stellt die App auf ihre Mitte scharf, und einmal
  auf den unteren Rand, wenn die kleine Schrift nach 1,5 s noch fehlt.
- Der automatische Zoom (`lib/scan/auto_zoom.dart`) misst die Größe der
  Karte am Abstand von Titelzeile (7 % der Kartenhöhe) und Fußzeile (95 %)
  und stellt nach, bis die Karte den Rahmen füllt. Auf dem iPhone bleibt er
  zwischen 2,2- und 3,5-fach: Darunter wäre die Karte für die Hauptkamera
  zu nah zum Scharfstellen, darüber rechnet die Kamera nur noch hoch.
  Er ist ein eigener Schalter im Feld für Zoom und Schärfe; wer den Regler
  bewegt oder mit zwei Fingern zoomt, schaltet ihn damit aus.
- Unter Android rechnet der automatische Zoom seinen Bereich aus den
  Kennwerten der Kamera (Brennweite, Sensorgröße, Naheinstellgrenze;
  `ZoomPlan`): so, dass die Karte den Rahmen wie am iPhone aus 20 bis 33 cm
  füllt. Bis 1.0.13 stand er dort bei 1,0-fach; die Karte füllte den Rahmen
  dann erst aus rund 10 cm. Das Scan-Protokoll nennt die Werte des Geräts.
- Unter Android ruft der Scan die Texterkennung direkt auf (`MainActivity`,
  Kanal `tcg_collector/lesen`) statt über das Plugin: mit zwei Erkennern,
  die beide Lesedurchgänge gleichzeitig annehmen, und nur den Zeilen als
  Antwort. ML Kit reiht unter Android alle Lesedurchgänge einer App in eine
  gemeinsame Warteschlange; gewonnen wird so nur die Zeit, in der der zweite
  Durchgang sein Bild vorbereitet. Ein zweiter Leser in einem eigenen
  Prozess war langsamer (131 statt 83 ms für beide Durchgänge) und ist nicht
  eingebaut. Seit 1.35.1 schneidet Android ein 4K-Bild wie das iPhone erst
  auf den Bereich der Karte zu und halbiert dann (`cropNv21` im
  Viererraster): bei Magic 60 statt 80 ms je Bild. Bei Magic liest der erste Durchgang dann nur den oberen Teil der
  Karte, den Kartentext läse er sonst doppelt. Der Bildstrom der Kamera ruht
  im Leerlauf und solange eine Rückfrage offen ist, weil das Kamera-Plugin
  dort jedes Bild über den Haupt-Thread der App reicht. Gemessen wird mit
  `integration_test/tempo_test.dart` (die Testfotos als Kamerabilder, im
  Profil-Bau über `flutter drive`); `tool/emulator_kamera.py` stellt die
  Kamera eines Emulators vor ein Poster mit einer Karte,
  `tool/emulator_karten.py` nacheinander vor mehrere Karten.
- `integration_test/licht_test.dart` liest die Testkarten in neun
  nachgestellten Lichtlagen (wenig Licht mit Rauschen, überbelichtet,
  Schleier, Schlagschatten, Spiegelung, warmes Licht) auf dem alten und dem
  neuen Leseweg. Stand 04.12.2026, 16 Karten in zwei Lagen, je Lichtlage 32
  Einzelbilder: Name 231 von 288 (alt) und 232 (neu), Kennung 129 und 124.
  Wenig Licht trifft vor allem die kleine Schrift (Kennung 8 von 32, bei
  sehr wenig Licht 0); dort hilft die Lampe im Scan. Kommt bei Magic drei
  Bilder in Folge keine Nummer an, liest der erste Durchgang wieder das
  ganze Bild.
- Seit 1.0.15 geht auch das iPhone diesen Weg (`AppDelegate.swift`, Klasse
  `ScanReader`, derselbe Kanal): Das Bild entsteht direkt aus den Bytes der
  Kamera, zwei Erkenner lesen gleichzeitig, bei Magic liest der erste nur
  den oberen Kartenteil. Das ML-Kit-Plugin rechnete dort jedes Bild vor dem
  Lesen über die Grafikkarte um (ein neuer `CIContext` je Aufruf, auf dem
  Haupt-Thread), zweimal je Kamerabild. Im iPhone-Simulator (Debug-Bau,
  1080 x 1920, 16 Testkarten) brauchte ein Kamerabild damit 237 ms, auf dem
  direkten Weg 38 ms (Magic) und 42 ms (Yu-Gi-Oh); gelesen wird Bild für
  Bild dasselbe (128 Bilder in acht Lagen und 288 im Lichttest, je ganzes
  Bild über das Plugin und direkt). Der Lichttest dort: Name 219 von 288
  (alt) und 224 (neu, Magic nur oben), Kennung 133 und 129. Auf einem
  echten iPhone ist der Abstand nicht gemessen,
  dort rechnet eine echte Grafikkarte. Der Simulator kennt keinen
  Profil-Bau: `flutter test integration_test/tempo_test.dart -d <Simulator>`,
  mit `--dart-define=PLUGIN=true` über das Plugin. Der automatische Zoom
  rechnet seinen Bereich am iPhone jetzt ebenfalls aus den Angaben der
  Kamera (Bildwinkel und Naheinstellgrenze); für ein iPhone 14 Pro kommen
  die bisherigen Werte heraus (2,5-fach, Grenzen 2,2 und 3,5).

Bei Yu-Gi-Oh wird der Ausschnitt für den Druckcode vor dem Lesen
aufbereitet (`lib/scan/print_code_boost.dart`). Versuch an den sieben
Yu-Gi-Oh-Testfotos in fünf Bildgrößen und Schärfen (`integration_test/
druckcode_test.dart`, 35 Fälle): Schärfen 15 Codes richtig, Kontrast und
Schärfen 12, enger Streifen um den Code 10, Kontrast 9, ohne Aufbereitung 8,
Schwarzweiß (Otsu) 0. Weich gezeichnete Bilder (wie bei Wackeln oder ohne
Fokus) las fast keine Variante. Der Scan beginnt mit Schärfen, bleibt bei
der Aufbereitung, die zuletzt gewirkt hat (gemerkt über den Neustart), und
nimmt nach vier Bildern ohne Code die nächste.

Seit 1.19.0 macht der Scan das bei Magic genauso, für die Sammlernummer
unten links, mit eigener Reihenfolge und eigenem Gedächtnis. Versuch an den
neun Magic-Testfotos in neun Lichtlagen und zwei Lagen im Rahmen (162 Bilder,
`integration_test/magic_lesbarkeit_test.dart`, richtige Nummer vor dem
Schrägstrich): ohne Aufbereitung 79, Kontrast 80, Schärfen 88, Streifen unten
links 89, irgendeine davon 94. Schärfen und Streifen lesen in keiner Lichtlage
weniger als ohne. Der Scan beginnt bei Magic ohne Aufbereitung (wie bis
1.18.0) und probiert erst nach vier Bildern ohne Nummer Schärfen, dann den
Streifen, dann Kontrast.

Ende zu Ende gemessen (seit 0.9.31, `integration_test/druckcode_test.dart`):
je Fall fünf Kamerabilder mit Rauschen und leicht verschobenem Rahmen,
Abstimmung über die Bilder und Nachschlagen wie in der App, feste Saat.
Mit abgeschalteter Ein-Set-Regel (der Druckcode muss den Druck allein
bestimmen, wie bei Karten mit Nachdrucken): ohne Aufbereitung 15 von 35,
Schärfen 15, mit dem Abgleich gegen die Drucke der Karte (ein Lesefehler mit
Kartencode, Bruchstücke wie „8DE009“) Schärfen 18, Kontrast mit Schärfen
dreifach 17, Wechsel der Aufbereitung von Bild zu Bild 14; keine Variante
übernahm je einen falschen Druck. Mit der Ein-Set-Regel 19 von 35. Was
fehlt, sind Bilder, in denen weder Kartencode noch Titel lesbar sind
(halbe Größe und weich): Das holt keine Aufbereitung zurück.

Der Fototest misst beides: `kennung_gelesen` und je Foto `fuellung` (Soll
1,0, weil die Lage der Karte im Foto bekannt ist).

Aus der Layout-Vorgabe (`kartenlayouts.json`, Thread „Kartenlayouts für den
Scan erfassen“) übernommen: Nummer ohne Gesamtzahl unten links und am Ende
der Retro-Copyright-Zeile, die Regel „U 0123“ nicht in der Copyright-Zeile,
Druckcodes von Sondereditionen, T statt 7, kein Warten auf eine Nummer bei
Karten, die es nur vor Exodus (Juni 1998) gab, und Zweitnamen in großer
Schrift (`flavor_name`) als Suchnamen. Bewusst nicht: fester Schärfepunkt je
Muster (der Autofokus läuft ruhiger ungestört), schmalere Lesezone (im
Ersatztest kein Gewinn), eigenes Motivfeld für Pendel (Kamera- und
Vergleichsbild nutzen ohnehin dasselbe Feld), gedrehte Layouts (bräuchte
ein gedrehtes Lesen jedes Bildes) und eigene Felder `frame`/`layout` (das
Erscheinungsdatum reicht für die Regel oben).

## Datenquellen

Alle Daten lädt die App selbst und hält sie aktuell (Bibliothek, Daten). Es
gibt keine fest eingebauten Listen.

| Was | Quelle | Aktualisierung |
| --- | --- | --- |
| Preise und Katalog | Cardmarket, öffentliche Dateien | von selbst: beim Öffnen, beim Zurückkommen und stündlich, solange die App läuft; geladen wird höchstens alle drei Stunden und nur eine geänderte Datei (Cardmarket legt sie täglich neu ab) |
| Magic, englisch, mit Bildern | Scryfall, Gesamtabzug `default_cards` | täglich: neue und gewachsene Sets |
| Magic, deutsche Namen und Bilder der deutschen Drucke | Scryfall, Gesamtabzug `all_cards`, danach je Set | mit jedem neuen oder gewachsenen Set |
| Yu-Gi-Oh, englisch, mit Bildern | YGOPRODeck | bei neuer Datenfassung |
| Yu-Gi-Oh, deutsche Namen und deutsche Drucke mit Seltenheit | DawnbrandBots/yaml-yugi (`cards.json`, dazu `skill.json` für Skill-Karten) | bei neuen Karten, sonst wöchentlich, auf Knopfdruck jederzeit |
| Magic, Bannlisten der acht Formate | Scryfall, Suche nach verbotenen und eingeschränkten Karten | täglich, auf Knopfdruck jederzeit |
| Yu-Gi-Oh, Liste der verbotenen und limitierten Karten (TCG, Edison) | DawnbrandBots/yaml-yugi-limit-regulation | täglich (nur bei geänderter Datei), auf Knopfdruck jederzeit |
| Yu-Gi-Oh, Kartenpools (TCG, GOAT, Edison, Speed Duel) und Liste für GOAT | YGOPRODeck, mit den Kartendaten | bei neuer Datenfassung |

Für Decks fragt die App online nach, was die Kartendaten nicht enthalten:
Farben, Typen und erlaubte Formate je Karte (Scryfall, auf dem Gerät gemerkt
und nach einem neuen Set neu gefragt), die Game Changer (Scryfall, täglich)
und Combos,
Landzerstörung und Extrazüge eines EDH-Decks (Commander Spellbook, erneut nur
bei geänderter Liste). Ohne Netz bleibt der letzte Stand.

Geladen wird eine Datei nur, wenn sie sich geändert hat (ETag). Stand der
Messung am 01.12.2026: rund 13.300 von 14.709 Yu-Gi-Oh-Karten haben einen
deutschen Namen (der Rest ist großteils nie auf Deutsch erschienen), 30.555
Magic-Karten ebenso, zu 49.920 deutschen Magic-Drucken gibt es
ein Bild der deutschen Karte. Deutsche Bilder für Yu-Gi-Oh bietet keine der
Quellen. Yugipedia wird nicht abgerufen: Die Seite sperrt automatische Abrufe.

## Prüfen

    flutter analyze
    flutter test

Sprache: Jeder Text, den die App zeigt, steht als `tr('Deutsch', 'English')`
(`lib/core/language.dart`), Deutsch zuerst. Zahlen, Beträge und Daten über
`formatNumber`, `formatEuro`, `formatDate`. Was bewusst deutsch bleibt (Muster
zum Lesen deutscher Karten), trägt `// l10n-ok`. Das Skript listet deutsch
aussehende Texte, die noch nicht übersetzt sind:

    python3 tool/l10n_check.py

Rundgang durch alle Bildschirme mit Beispielkarten, ohne Netz und ohne
Kamera, zum Ansehen auf einem Gerät oder im iOS-Simulator (der Test wartet
an jeder Station, Bildschirmfotos macht man von außen):

    flutter test integration_test/rundgang_test.dart -d <gerät>

Mit `--dart-define=SPRACHE=en` läuft er auf Englisch und meldet an jeder
Station Texte, die noch deutsch aussehen (Zeilen `DEUTSCH`).

Die Bilder in dieser README entstehen mit echten Beispielkarten und Preisen
(braucht Netz, lädt die Kartendaten in eine eigene Datenbank des Tests):

    flutter test integration_test/readme_bilder_test.dart -d <gerät>

Mit `--dart-define=SPRACHE=en` entstehen die englischen Bilder für die
README.md (`docs/screenshots/en/`).

Preisalarm zum Ansehen, mit Beispielkarten und Stationen wie beim Rundgang.
Mit `--dart-define=GERAET=echt` kommen die echte Frage nach Mitteilungen und
eine echte Mitteilung; beides beantwortet und tippt man von außen:

    flutter test integration_test/preisalarm_test.dart -d <gerät>

Verkaufsvorschlag zum Ansehen, ebenfalls mit Beispielkarten und Stationen
(`--dart-define=SPRACHE=en`, `SPIEL=yugioh`, `DUNKEL=true`):

    flutter test integration_test/verkaufsvorschlag_test.dart -d <gerät>

Ordner der Decks zum Ansehen, mit denselben Schaltern:

    flutter test integration_test/deck_ordner_test.dart -d <gerät>

Preisverlauf einer Karte zum Ansehen (`--dart-define=SPRACHE=en`,
`DUNKEL=true`):

    flutter test integration_test/preisverlauf_test.dart -d <gerät>

Stresstest: alles schnell und durcheinander, wie es ein Mensch tun könnte
(Tabs im Takt, Kamera an und aus, Blätter und Menüs, App in den Hintergrund,
zum Schluss ein Zufallslauf mit rund 400 Schritten). Er sammelt jede
Meldung von Flutter und nennt den Abschnitt. Im Android-Emulator vorher die
Kamera erlauben (`adb shell pm grant com.stovecode.tcg_collector
android.permission.CAMERA`), sonst steht die Frage danach im Weg:

    flutter test integration_test/stresstest_test.dart -d <gerät>

Fototest mit ML Kit auf Gerät oder Emulator (Fotos liegen in den
Projektdateien, lokal unter `fototest/fotos/`):

    python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
    adb reverse tcp:8765 tcp:8765
    flutter test integration_test/fototest_test.dart -d <gerät>

## Bauen

    flutter build apk --release --target-platform android-arm64

Mit `android/key.properties` (nicht im Git) signiert der eigene Schlüssel,
sonst der Debug-Schlüssel des Rechners. Ablauf eines Release: [RELEASING.md](RELEASING.md).

## Technische Dokumentation

Architektur, Daten, Scan-Logik, Funktionen und Entwicklung stehen als eigene
Dokumentation unter [doku/](doku/README.md). Sie startet mit Docker:

    docker compose -f doku/docker-compose.yml up -d --build

Danach steht sie unter http://localhost:8080.

## Datenquellen, Marken, Datenschutz, Lizenz

- Bedingungen der Datenquellen und Marken: [THIRD_PARTY.md](THIRD_PARTY.md)
- Datenschutz: [PRIVACY.md](PRIVACY.md)
- Lizenz des Codes: [PolyForm Noncommercial License 1.0.0](LICENSE), dazu [NOTICE](NOTICE) und [TRADEMARKS.md](TRADEMARKS.md). Der Quellcode ist öffentlich, Deckfux gilt aber als „source available“ und nicht als Open Source im Sinn der Open Source Initiative:
  - Jeder darf die App und den Code für nicht-kommerzielle Zwecke nutzen, kopieren, ändern und weitergeben, etwa privat, als Hobby oder in einer gemeinnützigen oder Bildungseinrichtung.
  - Kommerzielle Nutzung ist nicht erlaubt, auch nicht das Verkaufen der App oder einer geänderten Kopie.
  - Wer den Code oder eine Kopie weitergibt, muss die Lizenzbedingungen und die Zeile `Required Notice` aus [NOTICE](NOTICE) mitgeben, die den Urheber nennt.
  - Kopien und Forks dürfen nicht „Deckfux“ heißen und nicht das Fuchs-Logo nutzen, siehe [TRADEMARKS.md](TRADEMARKS.md).
  - Anfragen für eine andere Lizenz über [github.com/StoveCode](https://github.com/StoveCode).
  - Frühere Versionen behalten ihre Lizenz: bis einschließlich 1.1.0 Apache License 2.0 (Tags bis `v1.1.0`), ab 1.1.1 bis zum Wechsel Apache License 2.0 mit Commons Clause. Maßgeblich ist die LICENSE-Datei im jeweiligen Release-Tag.
  - Beiträge: siehe [CONTRIBUTING.md](CONTRIBUTING.md).
- Warum diese Lizenz? Deckfux soll kostenlos bleiben und in die App-Stores kommen. Das hat die Auswahl eingeschränkt:
  - Copyleft-Lizenzen wie die GPL gelten als unvereinbar mit den Bedingungen von Apples App Store. Die Free Software Foundation hat das [2010 beim Programm GNU Go](https://www.fsf.org/news/2010-05-app-store-compliance) festgestellt, und im Januar 2011 wurde [VLC aus demselben Grund aus dem App Store entfernt](https://www.engadget.com/2011-01-08-vlc-app-removed-from-app-store.html).
  - Freizügige Lizenzen wie MIT oder Apache 2.0 funktionieren in den Stores, erlauben aber jedem, die App unter eigenem Namen zu veröffentlichen und damit Geld zu verdienen.
  - Die Commons Clause ab 1.1.1 ist ein Zusatz zur Apache-Lizenz und schließt nur das Verkaufen aus. PolyForm Noncommercial ist ein einziger Lizenztext, der nur nicht-kommerzielle Nutzung erlaubt.
  - Es brauchte also eine Lizenz, bei der der Code öffentlich und frei nutzbar bleibt, die App trotzdem in die Stores kann und niemand eine Kopie als seine eigene ausgeben und damit Geld verdienen darf. Das leistet PolyForm Noncommercial.
- Kartendaten sind nicht Teil des Repos und behalten die Bedingungen ihrer Quellen.

Deckfux ist inoffizielle Fan-Software. Kartennamen, -texte und -bilder:
© Wizards of the Coast (Magic: The Gathering) und © Konami (Yu-Gi-Oh!).

