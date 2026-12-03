#!/usr/bin/env python3
"""Findet Texte in Dart-Dateien, die deutsch aussehen und nicht in tr(...) stehen.

Aufruf: python3 tool/l10n_check.py [Dateien oder Ordner …]   (Vorgabe: lib)

Kommentare, Importe und alles innerhalb von tr(...) zählen nicht. Was übrig
bleibt, ist entweder ein vergessener Text der Oberfläche oder etwas, das
bewusst deutsch bleibt (Muster zum Lesen deutscher Karten, gespeicherte
Schlüssel). Für Letzteres die Zeile mit `// l10n-ok` markieren.
"""
import os
import re
import sys

GERMAN = re.compile(
    r"[äöüÄÖÜß]|\b(und|oder|nicht|kein|keine|keinen|der|die|das|ist|sind|mit|für|von|zu|zum|zur|auf|bei|noch|"
    r"alle|Alle|Karte|Karten|wählen|laden|lädt|Fehler|zurück|Zurück|löschen|Löschen|speichern|Speichern|"
    r"Abbrechen|hinzufügen|Hinzufügen|suchen|Suchen|Seite|Neue|Neues|Wert|fehlen|fehlt|gefunden|Einstellungen|"
    r"Bibliothek|Handel|Sammlung|Druck|Drucke|Preis|Preise|Zustand|Seltenheit|Sprache|Datei|Daten|Sicherung|"
    r"Versionen|wird|werden|kann|bitte|jetzt|immer|nur|schon|hier|dann|wenn|als|auch|aus|ein|eine|einen|dem|den|"
    r"des|im|am|um|es|du|dein|deine|Ja|Nein|Fertig|Weiter|Schließen|Bearbeiten|Teilen|Kopieren|Entfernen|"
    r"Umbenennen|Anzeigen|Ansehen|Öffnen|Hell|Dunkel|Verkauf|Einkauf|Verkauft|Bestellt|Vorgemerkt|Verschickt|"
    r"Angekommen|Leer|leer|Stück|Anzahl|Bild|Bilder|Titel|Name|Namen|unbekannt|gelesen|erkannt|sicher|unsicher|"
    r"Gerät|Kamera|Licht|Zoom|Spiel|Spiele|wie|was|wo|nach|vor|über|unter|ohne|gegen|bis|seit|beim|vom|ins)\b"
)

STRING_START = re.compile(r"(r)?('''|\"\"\"|'|\")")


def scan(src):
    """Gibt (Zeile, Text) für jedes Literal außerhalb von tr(...) und Kommentaren."""
    out = []
    i, n, line = 0, len(src), 1
    depth_tr = []  # Klammertiefen, bei denen ein tr( offen ist
    paren = 0

    def read_string(i, line):
        m = STRING_START.match(src, i)
        raw, q = m.group(1) is not None, m.group(2)
        j = m.end()
        start_line = line
        buf = []
        while j < n:
            if src.startswith(q, j):
                return j + len(q), line, start_line, ''.join(buf)
            c = src[j]
            if c == '\n':
                line += 1
            if not raw and c == '\\':
                buf.append(src[j:j + 2])
                j += 2
                continue
            if not raw and c == '$' and j + 1 < n and src[j + 1] == '{':
                # Einschub ${…}: bis zur passenden Klammer, Strings darin beachten.
                k, d = j + 2, 1
                while k < n and d:
                    if src[k] in '\'"':
                        k, line, _, _ = read_string(k, line)
                        continue
                    if src[k] == '\n':
                        line += 1
                    if src[k] == '{':
                        d += 1
                    elif src[k] == '}':
                        d -= 1
                    k += 1
                buf.append('${…}')
                j = k
                continue
            buf.append(c)
            j += 1
        return j, line, start_line, ''.join(buf)

    while i < n:
        c = src[i]
        if c == '\n':
            line += 1
            i += 1
            continue
        if src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
            continue
        if src.startswith('/*', i):
            j = src.find('*/', i)
            j = n if j < 0 else j + 2
            line += src.count('\n', i, j)
            i = j
            continue
        if c in '\'"' or (c == 'r' and i + 1 < n and src[i + 1] in '\'"' and not (i > 0 and (src[i - 1].isalnum() or src[i - 1] == '_'))):
            j, line2, start_line, text = read_string(i, line)
            if not depth_tr:
                out.append((start_line, text))
            line = line2
            i = j
            continue
        if c == '(':
            paren += 1
            # tr( als eigenes Wort
            if i >= 2 and src[i - 2:i] == 'tr' and (i < 3 or not (src[i - 3].isalnum() or src[i - 3] in '_.$')):
                depth_tr.append(paren)
            i += 1
            continue
        if c == ')':
            if depth_tr and depth_tr[-1] == paren:
                depth_tr.pop()
            paren -= 1
            i += 1
            continue
        i += 1
    return out


def files(args):
    for a in args or ['lib']:
        if os.path.isdir(a):
            for root, _, fs in os.walk(a):
                for f in sorted(fs):
                    if f.endswith('.dart') and not f.endswith('.g.dart'):
                        yield os.path.join(root, f)
        else:
            yield a


def main():
    total = 0
    for path in files(sys.argv[1:]):
        src = open(path, encoding='utf8').read()
        lines = src.split('\n')
        for ln, text in scan(src):
            code_line = lines[ln - 1]
            s = code_line.strip()
            if s.startswith('import ') or s.startswith('export ') or s.startswith('part ') or 'l10n-ok' in code_line:
                continue
            if GERMAN.search(text):
                total += 1
                print(f'{path}:{ln}: {text[:100]}')
    print(f'{total} Fundstellen', file=sys.stderr)


if __name__ == '__main__':
    main()
