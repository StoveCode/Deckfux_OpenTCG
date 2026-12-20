# Lebenspunkte

Der Zähler für Lebenspunkte liegt in `lib/play`. Er hat keine Verbindung zu Kartendaten oder Netz und ist der kleinste abgeschlossene Bereich der App.

## Aufbau

| Klasse | Datei | Aufgabe |
| --- | --- | --- |
| `LifeFormat` | [`life_game.dart`](../referenz/code/play.md#life-game-dart) | Ein Format mit Startleben und Sonderregeln. |
| `LifeGame` | [`life_game.dart`](../referenz/code/play.md#life-game-dart) | Ein laufendes Spiel: Spieler, Stände, Marken, Verlauf. Reine Logik ohne Oberfläche. |
| `LifeCounter` | [`life_game.dart`](../referenz/code/play.md#life-game-dart) | Der Dienst: je Spiel ein laufendes Spiel und welches vorn ist. Speichert den Stand. |
| `LifeCounterScreen` | [`life_counter_screen.dart`](../referenz/code/play.md#life-counter-screen-dart) | Die Oberfläche. |
| `LifeColor` | [`life_game.dart`](../referenz/code/play.md#life-game-dart), [`life_colors.dart`](../referenz/code/play.md#life-colors-dart) | Farbe eines Spielers. |

## Formate

| Schlüssel | Spiel | Startleben | Besonderheit |
| --- | --- | --- | --- |
| `classic` | Magic | 20 | Standard, Pioneer, Modern, Legacy, Vintage, Pauper, Limited |
| `commander` | Magic | 40 | Commander-Schaden: ab 21 durch denselben Commander verloren (`commanderLimit`) |
| `brawl` | Magic | 25 zu zweit, 30 ab drei Spielern | Commander-Schaden zählt nicht |
| `duel` | Yu-Gi-Oh | 8000 | |
| `speed` | Yu-Gi-Oh | 4000 | Speed Duel |

Die Quellen der Zahlen (Comprehensive Rules, Regelbuch und Speed-Duel-Seite von Konami) stehen mit Lesedatum im Kommentar an `LifeFormat`.

`LifeFormat.forDeck` ordnet dem Format eines Decks das Zählformat zu. Aus einem Deck heraus öffnet der Zähler deshalb gleich passend: ein EDH-Deck zählt mit 40 Leben und Commander-Schaden (`openLifeCounter`). Läuft dort noch ein Spiel in einem anderen Format, entscheidet der Nutzer, ob es weitergeht.

## Regeln im Zähler

- **Spielerzahl:** Bei Magic zwei bis sechs (`minPlayers`, `maxPlayers`), bei Yu-Gi-Oh immer zwei. EDH beginnt mit vier, alles andere mit zwei (`usualPlayers`).
- **Leben:** Bei Yu-Gi-Oh fällt es nicht unter null. Bei Magic darf es das (`LifeGame.change`).
- **Marken** (`LifeMark`): Gift, Commander-Steuer (Schritt zwei), Energie, Erfahrung, Verstrahlung. Ab zehn Giftmarken hat ein Spieler verloren (`poisonLimit`).
- **Commander-Schaden** kostet zugleich Leben (`commanderHit`). Eine Korrektur gibt es zurück.
- **Verloren:** `lost` sagt es nur an. Der Zähler zählt weiter.
- **Verlauf:** Jede Änderung ist ein `LifeEvent`. Mehrere schnelle Tipps auf dasselbe stehen als eine Zeile. Der Verlauf fasst höchstens 300 Einträge (`_logLimit`).
- **Farben:** Acht Farben, jede am Tisch nur einmal. Zum Spielstart werden sie zugelost, und zwar so, dass sie möglichst weit auseinanderliegen (`LifeColor.pick`). Eine selbst gewählte Farbe bleibt wie der Name über ein neues Spiel hinweg auf dem Platz.

Ein anderes Format ist ein neues Spiel. Ist im laufenden schon etwas geschehen, fragt die App vorher (`_setFormat`). Ändert sich nur die Spielerzahl, behält ein laufendes Spiel seine Stände (`LifeGame.setPlayers`).

## Oberfläche

Bei Magic hat jeder Spieler ein Feld, zu ihm hin gedreht. Bei Yu-Gi-Oh ist es ein Rechner für beide Spieler. Der Bildschirm bleibt an, solange der Zähler offen ist ([Start und Lebenszyklus](../architektur/lebenszyklus.md)).

Der Zähler öffnet sich an zwei Stellen: im Reiter „Decks“ und in einem Deck (`openLifeCounter` in [`decks_screen.dart`](../referenz/code/trade.md#decks-screen-dart)).

## Speicherung

`LifeCounter` schreibt den Stand als JSON unter dem Schlüssel `life_counter` in die Tabelle `meta`. Er überlebt das Schließen der App. Der Schlüssel gehört zu den Einstellungen, die die [Sicherungsdatei](../daten/sicherung.md) mitnimmt (`BackupExtras.settingKeys`). Passt beim Lesen etwas nicht, beginnt ein neues Spiel (`LifeGame.fromJson`).

## Tests

`test/life_game_test.dart` prüft die Logik ohne Oberfläche, `test/life_counter_screen_test.dart` die Bedienung.
