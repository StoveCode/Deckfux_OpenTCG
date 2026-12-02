# Kartenlayouts für den Scan

Stand der Messung: 01.12.2026, am 02.12.2026 mit App-Version 0.9.11 abgeglichen. Bericht mit allen Belegen: https://claude.ai/artifact/F88gTCUkyM1dAWVsxpxqas

Im Repository liegen nur `kartenlayouts.json` und diese Datei. Messdaten und Skripte (`messung/`) liegen im Projektordner unter `kartenlayouts/messung/`.

## Was hier liegt

| Datei | Inhalt |
| --- | --- |
| `kartenlayouts.json` | Die Tabelle für den Scan: je Muster Lage der großen Schrift (Anker), Lesezone und Schärfepunkt der kleinen Schrift, Form des Textes, Zahl der Belege. |
| `messung/make_spec.py`, `notes.py`, `pool_mtg.py` | Erzeugen `kartenlayouts.json` aus den Messdaten. Reihenfolge: `pool_mtg.py`, `notes.py`, `make_spec.py kartenlayouts.json`. |
| `messung/mtg_meas.jsonl` | Rohmessung Magic: 577 Scans, je Bild alle gelesenen Zeilen mit Lage und die zugeordneten Felder. |
| `messung/mtg_agg.json`, `mtg_pool.json` | Magic je Gruppe und je Fußzeilen-Muster zusammengefasst. |
| `messung/ygo_meas.json` | Rohmessung Yu-Gi-Oh: 118 Katalogbilder (Nachbildungen ohne Druckcode, nur Skill-Karten sind Scans). |
| `messung/photo_ygo.json`, `photo_mtg.json` | Lage der kleinen Schrift auf den Testfotos aus `fototest/fotos`. |
| `messung/zone_test_ygo.json` | Lesetest an den 7 Yu-Gi-Oh-Fotos: ganzes Foto, heutiger Ausschnitt, schmale Zonen. |
| `messung/parser_test_mtg.py`, `.json` | Nachbau von `SignalParser._findCollector` (App 0.9.11, Commit 18cd602) über die Zeilen der 577 Scans, mit und ohne Lage-Regeln. Ergebnis: 342 richtige Nummern auf 549 Kartenseiten, mit den Lage-Regeln 392. |
| `messung/*.py` (übrige) | Stichprobe ziehen, Bilder laden, messen, Prüfbögen bauen. |

## Koordinaten

Alle Lagen sind Anteile der Karte als `[links, oben, rechts, unten]`, 0,0 ist die linke obere Kartenecke. Das entspricht den Rahmenkoordinaten der App (`OcrLine`), wenn die Karte den Rahmen füllt. Der Rahmen der App ist 63:88, eine Yu-Gi-Oh-Karte 59:86 und damit rund 4 % schmaler; die Lesezonen haben dafür Zugabe.

## Grenzen

- Gelesen wurde mit RapidOCR (PP-OCRv3), nicht mit ML Kit. Die Lagen gelten unabhängig davon, die Lesequoten nicht.
- Yu-Gi-Oh: Lage von Druckcode und Kartencode nur aus 7 Fotos eines Sets (MAMS) und 7 Skill-Scans. Pendel, alte Drucke, Spielmarken und Field-Center-Karten sind nicht gemessen.
- Magic: Stichprobe von 528 aus 111.109 Papierdrucken. Gedrehte Layouts (Split, Raum, Kampf, Weltenkarte) nur automatisch gemessen.
- Dieser Ordner enthält keinen App-Code. Eingebaut wird im Scan-Thread.
