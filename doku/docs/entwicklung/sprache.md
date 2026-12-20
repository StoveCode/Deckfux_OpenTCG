# Zweisprachigkeit

Die Oberfläche gibt es auf Deutsch und Englisch. Die App nutzt dafür keine ARB-Dateien und kein Paket für Übersetzungen, sondern eine einzige Funktion.

## `tr`

```dart
String tr(String de, String en) => appLanguage == AppLanguage.en ? en : de;
```

Sie steht in [`language.dart`](../referenz/code/core.md#language-dart). Jeder Text, den die App zeigt, wird so geschrieben, Deutsch zuerst:

```dart
Text(tr('Abbrechen', 'Cancel'))
tr('$n Karten', n == 1 ? '1 card' : '$n cards')
```

Warum so:

- Beide Fassungen stehen nebeneinander an der Stelle, an der der Text gebraucht wird. Fehlt eine, übersetzt der Code nicht.
- Texte mit Zahlen, Einzahl und Mehrzahl bleiben gewöhnlicher Dart-Code.
- Es gibt keinen Erzeugungsschritt und keine Schlüssel, die veralten können.

Der Preis: Eine dritte Sprache hieße, jede Stelle anzufassen ([Entscheidungen](../architektur/entscheidungen.md)).

## Sprache wählen und wechseln

`appLanguage` ist eine globale Variable. `AppSettings.language` setzt sie und speichert die Wahl unter `app_language`. Beim ersten Start fragt [`LanguageScreen`](../referenz/code/settings.md#language-screen-dart) danach, die Frage steht in beiden Sprachen da.

Weil `tr` bei jedem Aufruf nachsieht, genügt nach einem Wechsel ein Neuaufbau der Oberfläche. Den löst `main.dart` aus ([Start und Lebenszyklus](../architektur/lebenszyklus.md)).

!!! warning "Keine übersetzten Texte in Konstanten"
    `static const title = tr(…)` geht nicht, und `static final title = tr(…)` friert die Sprache ein, die beim ersten Zugriff galt. Texte gehören in einen Getter oder direkt in `build`. Beispiele im Code: `DeckFormat.checks` und `AppSettings.librarySorts` sind Getter.

## Zahlen, Beträge, Daten

| Funktion | Datei | Ergebnis |
| --- | --- | --- |
| `formatNumber` | `core/language.dart` | Feste Nachkommastellen, Komma im Deutschen, Punkt im Englischen |
| `formatCount` | `core/language.dart` | Ganze Zahl mit Tausendertrennung |
| `formatDate`, `formatDateTime` | `core/language.dart` | Datum in der Form der Sprache |
| `formatEuro` | `data/models.dart` | Betrag in Euro |

## Was nicht übersetzt wird

- **Kartennamen und Kartentexte** bleiben in der Sprache der Karte. Die App zeigt deutsche und englische Namen aus den Kartendaten, nicht aus dem Scan ([Kartendaten](../daten/kartendaten.md)).
- **Gespeicherte Schlüssel** wie `verkauf`, `vorgemerkt` oder `scan_automatik` sind deutsch und bleiben es. Sie stehen in der Datenbank und in Sicherungsdateien.
- **Muster zum Lesen deutscher Karten** im Scan.

Zeilen mit solchen Texten tragen den Kommentar `// l10n-ok`.

## Prüfen

```bash
python3 tool/l10n_check.py            # Vorgabe: lib
python3 tool/l10n_check.py lib/trade  # nur ein Ordner
```

Das Skript findet Texte in Dart-Dateien, die deutsch aussehen und nicht in `tr(...)` stehen. Kommentare, Importe und alles innerhalb von `tr(...)` zählen nicht. Was übrig bleibt, ist entweder ein vergessener Text der Oberfläche oder etwas, das bewusst deutsch bleibt und dann `// l10n-ok` bekommt.

Es erkennt Deutsch an Umlauten und an einer Liste häufiger Wörter. Das ist eine Heuristik: Ein deutscher Text ohne Umlaut und ohne eines dieser Wörter fällt durch. Deshalb gibt es zusätzlich den Rundgang auf Englisch, der an jeder Station Texte meldet, die noch deutsch aussehen:

```bash
flutter test integration_test/rundgang_test.dart -d <gerät> --dart-define=SPRACHE=en
```

## Sprache der Kartendaten

Die Sprache der Oberfläche und die Sprache der Kartendaten sind getrennt. Englische Kartendaten sind die Grundlage, deutsche Namen sind ein eigenes Paket je Spiel ([Quellen und Aktualisierung](../daten/quellen.md)). Wer die Oberfläche auf Englisch stellt, kann trotzdem deutsche Karten scannen und nach deutschen Namen suchen.

## Geteilte Sammlung

Die Webseite einer [geteilten Sammlung](../funktionen/teilen.md) folgt der Sprache der App beim Erzeugen. Die Daten darin sind in jeder Sprache gleich.
