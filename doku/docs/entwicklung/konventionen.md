# Konventionen

Diese Seite beschreibt, wie der Code im Repository tatsächlich aussieht. Sie ist aus dem Code abgelesen, eine eigene Stilrichtlinie führt das Projekt nicht. Die statische Prüfung nutzt die Regeln aus `flutter_lints` ohne eigene Zusätze (`analysis_options.yaml`).

## Sprache im Code

| Was | Sprache |
| --- | --- |
| Namen von Klassen, Methoden, Variablen | Englisch |
| Kommentare | Deutsch |
| Texte der Oberfläche | Deutsch und Englisch über `tr` ([Zweisprachigkeit](sprache.md)) |
| Gespeicherte Schlüssel (`meta`, Status) | überwiegend Deutsch |
| Namen der Integrationstests und Skripte | Deutsch |

## Kommentare sagen, warum

Kommentare beschreiben selten, was eine Zeile tut. Sie halten fest, warum sie so ist, oft mit Version und Anlass:

```dart
/// Läuft auch weiter, wenn man die Einstellungen verlässt: Niemand bleibt
/// die Minuten auf der Seite, und bis 1.29.4 blieben die übrigen Pakete
/// dann ohne Hinweis ungeladen.
Future<void> _runAll(…)
```

Typische Bestandteile:

- **„seit 1.21.4“** oder **„bis 1.29.4“**: seit wann etwas gilt oder was vorher schiefging.
- **Messwerte:** auf welchem Gerät, wie viele Millisekunden, wie viele Karten.
- **Quellen:** woher eine Zahl oder ein Format stammt, mit Lesedatum.
- **Anlass:** die Rückmeldung, die zu einer Änderung geführt hat, oft als wörtliches Zitat.

Diese Kommentare sind die wichtigste Quelle für Entscheidungen im Kleinen. Die [Code-Referenz](../referenz/code/index.md) dieser Dokumentation wird aus ihnen erzeugt.

## Aufbau einer Datei

- Eine Datei, ein Thema. Der Dateiname sagt es (`sell_suggestions.dart`, `rarity_probe.dart`).
- Logik und Oberfläche sind getrennt, wo es sich lohnt: `sell_suggestions.dart` rechnet, `sell_suggestions_screen.dart` zeigt. Reine Logik lässt sich ohne Gerät testen.
- Private Hilfen beginnen mit `_` und stehen in derselben Datei.
- Dart-Records statt kleiner Klassen für Rückgaben mit zwei oder drei Werten: `(int, String)?`, `({int place, int count, String? known})?`.

Endungen von Dateinamen und was sie bedeuten, listet [Aufbau des Codes](../architektur/aufbau.md).

## Zustand

- Ein Dienst je Bereich als `ChangeNotifier`, ohne Paket für Zustandsverwaltung ([Zustand und Dienste](../architektur/zustand.md)).
- Dienste schreiben Änderungen direkt in die Datenbank, etwa `AppSettings` über `setMeta` und `TradeStore` über seine `UPDATE`-Anweisungen.
- Mehrere Schreibvorgänge, die zusammengehören, laufen in einer Transaktion (`AppDb.atomically`, `ScanSession.bulk`).
- Abhängigkeiten werden überwiegend über den Konstruktor gereicht. Ein Paket für einen Service-Locator steht nicht in `pubspec.yaml`. Einige Dienste gibt es als einzelne Instanz: `CardImageStore.instance`, `ScanLog.instance`, `HostPause.shared`.

## Testbarkeit

Was ein Gerät, das Netz, die Uhr oder den Zufall braucht, kommt als Parameter herein: `http.Client`, `DateTime? now`, `Random? random`, `AlertDevice`. Mehr dazu unter [Tests](tests.md).

## Oberfläche

### Maße und Schrift

Abstände und Rundungen kommen aus `app_theme.dart`, nicht als freie Zahlen:

| Token | Werte |
| --- | --- |
| `Space` | `xs` 4, `s` 8, `m` 12, `l` 16, `xl` 24 |
| `Corner` | `small` 12, `large` 20 |
| Schrift der Überschriften, Kartennamen und Beträge | Zilla Slab (`slabFont`), liegt unter `assets/fonts` |

### Farben mit Bedeutung

| Farbe | Bedeutung |
| --- | --- |
| Grün | antippbar, gewählt, sicher erkannt, Gewinn |
| Bernstein | offen oder unsicher, etwa „Version prüfen“ |
| Rot | Fehler, Verlust und alles, was etwas wegnimmt (`destructiveButton`) |

Der Scan bleibt immer dunkel, unabhängig von der gewählten Darstellung.

### Bausteine

Einstellungen und Blätter bestehen aus denselben Bausteinen: `Group`, `GroupRow`, `GroupSwitch`, `GroupCheck`, `SheetBody`. Neue Seiten nutzen sie, damit Abstände, Tippflächen und Trennlinien überall gleich sind.

Regeln, die sich im Code als Kommentar wiederfinden:

- Jede Zeile sagt in wenigen Worten, was sie tut. Lange Erklärungen unter Gruppen sind die Ausnahme.
- Eine Meldung steht dort, wo ihr Anlass ist. Ein gescheitertes Paket gehört auf die Seite „Kartendaten“, nicht unter „Cardmarket-Preise“.
- Fehler stehen in Worten da, nicht als Ausnahmetext (`_why` in `settings_screen.dart`).
- Was etwas löscht, fragt vorher und ist rot.
- Viele Änderungen bieten „Rückgängig“ in der Meldung an (`undoMove`, `restoreLine`, `undoSharedImport`).

## Schlüssel für Tests

Bedienelemente, die ein Test antippt, tragen einen `ValueKey` mit sprechendem Namen: `scan-automatik`, `spiele-ausblenden`, `sprache-de`. Die Namen sind deutsch und bleiben stabil, auch wenn sich der Text der Zeile ändert.

## Rücksicht auf fremde Server

Jede neue Verbindung läuft über `ApiClient` mit Abstand zwischen den Anfragen, meldet sich mit der Kennung der App und hält sich an Pausen, die ein Server verlangt ([Netz und Rücksicht](../daten/netz.md)). Die README nennt als Beispiel Yugipedia: Die Seite wird nicht abgerufen, weil sie automatische Abrufe sperrt.

## Version und Änderungen

- Die Version steht an zwei Stellen und wird gemeinsam erhöht ([Bauen](bauen.md#version)).
- Änderungen an der Datenbank laufen beim Öffnen: neue Spalten per `ALTER TABLE … ADD COLUMN`, dazu einmalige Umzüge von Daten. Bestehende Datenbanken müssen jede Änderung mitmachen können ([Datenbank](../daten/datenbank.md#schema-und-anderungen)).
- Neue Felder in der Sicherung dürfen ältere Dateien nicht unlesbar machen ([Sicherung](../daten/sicherung.md)).
