# Architektur

Deckfux ist eine einzelne Flutter-App ohne eigenen Server. Dieser Abschnitt beschreibt, aus welchen Teilen sie besteht und wie die Teile zusammenarbeiten.

| Seite | Frage, die sie beantwortet |
| --- | --- |
| [Aufbau und Abhängigkeiten](aufbau.md) | Welche Ordner gibt es, was liegt darin, und wer nutzt wen? |
| [Start und Lebenszyklus](lebenszyklus.md) | Was passiert vom Start der App bis zum ersten Bild, und was läuft danach von selbst? |
| [Zustand und Dienste](zustand.md) | Wo liegt der Zustand, wie erfahren Bildschirme von Änderungen, wie kommt ein Dienst zu seinem Bildschirm? |
| [Android und iOS](plattform.md) | Was ist nativ gebaut, über welche Kanäle spricht Dart damit, und was läuft bei geschlossener App? |
| [Entscheidungen](entscheidungen.md) | Welche Grundsatzentscheidungen prägen den Code, und womit sind sie begründet? |

## Das Wichtigste in Kürze

- **Eine App, ein Prozess, eine Datei.** Alles Dauerhafte steht in einer SQLite-Datei auf dem Gerät ([Datenbank](../daten/datenbank.md)). Es gibt kein Konto und keinen Abgleich zwischen Geräten.
- **Dienste statt Framework.** Der Zustand liegt in wenigen Dienst-Klassen, die `ChangeNotifier` erweitern. Sie werden einmal in `HomeShell` gebaut und den Bildschirmen im Konstruktor mitgegeben. Ein Paket für Zustandsverwaltung oder Dependency Injection gibt es nicht ([Zustand und Dienste](zustand.md)).
- **Gegliedert nach Funktion.** Die Ordner unter `lib/` folgen den Funktionen der App (Scan, Bibliothek, Handel …) und nicht technischen Schichten. Oberfläche und Logik einer Funktion liegen nebeneinander ([Aufbau](aufbau.md)).
- **Schwere Arbeit in Isolates.** Das Einlesen der großen Dateien (Kartendaten, Preise) und die Bildverarbeitung des Scans laufen in eigenen Isolates, damit die Oberfläche flüssig bleibt ([Datenbank](../daten/datenbank.md#isolates), [Kamera](../scan/kamera.md)).
- **Nativer Code nur, wo Flutter nicht reicht.** Texterkennung ohne Umweg, Kamerafoto in voller Auflösung, Wachhalten des Bildschirms und geteilte Dateien sprechen über eigene Kanäle mit Kotlin und Swift ([Android und iOS](plattform.md)).
