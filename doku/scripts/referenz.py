"""Erzeugt die Referenzseiten der Dokumentation aus dem Quelltext der App.

Aufruf über erzeugen.py oder für sich: python3 doku/scripts/referenz.py
Es liest nur, was im Repository steht, und schreibt allein nach doku/docs/:

- referenz/code/…          je Ordner unter lib/ eine Seite: Dateien, Zeilen,
                           öffentliche Typen und Funktionen mit dem ersten
                           Absatz ihres Doc-Kommentars, dazu die Importe
                           zwischen den Ordnern
- referenz/datenbankschema.md   Tabellen, Spalten und Indizes aus
                           lib/data/app_db.dart
- referenz/pakete.md       Pakete aus pubspec.yaml und wo lib/ sie nutzt

So bleibt die Referenz beim Stand des Codes, ohne dass sie jemand pflegt.
Der Ort des Repositorys ist der Ordner über doku/ oder DECKFUX_REPO.
"""

import os
import re
import shutil
import sys
from collections import Counter, defaultdict
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ausgabe import DOCS, DOKU, open_out  # noqa: E402

REPO = Path(os.environ.get("DECKFUX_REPO") or Path(__file__).resolve().parent.parent.parent)
LIB = REPO / "lib"
GITHUB = "https://github.com/StoveCode/Deckfux_OpenTCG/blob/main"

if not LIB.is_dir() or not (REPO / "pubspec.yaml").is_file():
    raise SystemExit(f"Quelltext der App nicht gefunden (gesucht: {LIB}). DECKFUX_REPO zeigt auf das Repository.")

PUBSPEC = yaml.safe_load((REPO / "pubspec.yaml").read_text(encoding="utf-8"))
VERSION = str(PUBSPEC.get("version", "?"))
STAND = f"Erzeugt beim Bau der Dokumentation aus dem Quelltext, Version `{VERSION}` laut `pubspec.yaml`."

# Was die Ordner enthalten, in einem Satz: von Hand geschrieben, alles andere
# auf den Seiten kommt aus dem Code. Ein neuer Ordner erscheint ohne Satz.
FOLDER_NOTES = {
    "alerts": "Preisalarme: Alarme, Prüfung im Hintergrund, Mitteilungen, Seiten.",
    "cardmarket": "Die eingebettete Cardmarket-Webseite und das Lernen der Seltenheiten.",
    "core": "Querschnitt: Einstellungen, Aussehen, Sprache, Bildspeicher, Abruflimits, Sicherung, Update-Prüfung.",
    "data": "Datenbank, Datenquellen, Kartendaten, Preise, Zuordnung einer Karte (Resolver), Suche.",
    "library": "Bibliothek: Liste und Album, Kartenblatt, Filter, Ordner, Wert, Import und Export.",
    "play": "Zähler für Lebenspunkte.",
    "scan": "Kamera, Texterkennung, Abstimmung, Bildvergleich, Mehrfach-Scan und der Bestand der Bibliothek.",
    "settings": "Einstellungen, erster Start, Kartenbilder vorab, Seite „Datenverkehr“.",
    "share": "Sammlung teilen und geteilte Sammlungen anderer.",
    "trade": "Decks, Formate, Brackets, Verkauf und Einkauf, Verkaufsvorschlag.",
}

TYPE_DECL = re.compile(r"^(?:abstract |final |sealed |base |interface )*(class|enum|mixin|extension|typedef)\s+(\w+)")
IMPORT = re.compile(r"^import '([^']+)'", re.M)
TRIPLE = re.compile("'''|" + '"""')
KINDS = {
    "class": "Klasse",
    "enum": "Enum",
    "mixin": "Mixin",
    "extension": "Extension",
    "typedef": "Typ",
    "function": "Funktion",
    "getter": "Getter",
    "value": "Wert",
}


def escape(text: str) -> str:
    """Macht Text aus einem Kommentar markdownfest: Spitze Klammern außerhalb
    von Code werden Zeichen, [Name] wird Code."""
    parts = text.split("`")
    for i in range(0, len(parts), 2):
        part = re.sub(r"\[([A-Za-z_][\w.]*)\](?!\()", r"`\1`", parts[i])
        # Nur außerhalb der eben entstandenen Codestellen ersetzen.
        pieces = part.split("`")
        for j in range(0, len(pieces), 2):
            pieces[j] = pieces[j].replace("<", "&lt;").replace(">", "&gt;").replace("|", "\\|")
        parts[i] = "`".join(pieces)
    return "`".join(parts)


def first_paragraph(lines: list[str], limit: int = 420) -> str:
    """Erster Absatz eines Kommentars, gekürzt auf [limit] Zeichen."""
    words: list[str] = []
    for line in lines:
        line = line.strip()
        if not line:
            if words:
                break
            continue
        words.append(line)
    text = " ".join(words)
    if len(text) > limit:
        text = text[:limit].rsplit(" ", 1)[0].rstrip(",;:(") + " …"
    return escape(text)


def declaration(line: str):
    """(Art, Name) einer Deklaration auf oberster Ebene, oder None."""
    match = TYPE_DECL.match(line)
    if match:
        kind, name = match.group(1), match.group(2)
        if kind == "extension" and name == "on":
            return None
        return kind, name
    if not line or not (line[0].isalpha() or line[0] in "(_"):
        return None
    if re.match(r"(import|export|part|library|return|if|for|while|switch|case|else|try|catch)\b", line):
        return None
    getter = re.search(r"\bget\s+(\w+)", line)
    if getter:
        return "getter", getter.group(1)
    assign = re.search(r"(\w+)\s*=(?![=>])", line)
    paren = line.find("(")
    if assign and (paren < 0 or assign.start() < paren):
        return "value", assign.group(1)
    if paren > 0:
        # Name vor der Klammer; eigene Typparameter wie `name<T>(` zählen nicht dazu.
        before = line[:paren].rstrip()
        depth = 0
        while before.endswith(">") or depth:
            depth += {">": 1, "<": -1}.get(before[-1], 0)
            before = before[:-1]
            if not before:
                return None
        name = re.search(r"(\w+)$", before.rstrip())
        if name:
            return "function", name.group(1)
    plain = re.search(r"(\w+)\s*;", line)
    if plain:
        return "value", plain.group(1)
    return None


def parse_dart(path: Path):
    """Liest eine Dart-Datei: Zeilenzahl, Importe, Kopfkommentar, Deklarationen."""
    source = path.read_text(encoding="utf-8")
    lines = source.split("\n")
    imports = IMPORT.findall(source)

    # Kopfkommentar: ein //-Block vor dem ersten Import oder der Kommentar an `library;`.
    head: list[str] = []
    for index, line in enumerate(lines):
        if line.startswith("//") and not line.startswith("///"):
            head.append(line[2:].strip())
        elif line.startswith("///"):
            block = []
            while index < len(lines) and lines[index].startswith("///"):
                block.append(lines[index][3:].strip())
                index += 1
            if index < len(lines) and lines[index].startswith("library"):
                head = block
            break
        elif line.strip():
            break

    declarations = []
    doc: list[str] = []
    quote = ""  # offene dreifache Anführung: Zeilen darin sind Text (etwa SQL), kein Code
    for line in lines:
        inside = bool(quote)
        for mark in TRIPLE.findall(line):
            if not quote:
                quote = mark
            elif mark == quote:
                quote = ""
        if inside:
            continue
        if line.startswith("///"):
            doc.append(line[3:].strip())
            continue
        if line.startswith("@"):
            continue
        found = declaration(line) if line and not line[0].isspace() else None
        if found and not found[1].startswith("_"):
            declarations.append((found[0], found[1], first_paragraph(doc) if doc else ""))
        if line.strip():
            doc = []
    return {
        "lines": len(lines) - (1 if lines and lines[-1] == "" else 0),
        "imports": imports,
        "head": first_paragraph(head, limit=600) if head else "",
        "declarations": declarations,
    }


def number(value: int) -> str:
    """Zahl mit Punkt als Tausendertrenner."""
    return f"{value:,}".replace(",", ".")


def folder_of(rel: str) -> str:
    return rel.split("/")[0] if "/" in rel else "(lib)"


# --- Code nach Ordnern ---------------------------------------------------

files: dict[str, dict] = {}
for path in sorted(LIB.rglob("*.dart")):
    rel = path.relative_to(LIB).as_posix()
    files[rel] = parse_dart(path)

by_folder: dict[str, list[str]] = defaultdict(list)
for rel in files:
    by_folder[folder_of(rel)].append(rel)
folders = sorted(by_folder)

edges: Counter = Counter()
packages: dict[str, set[str]] = defaultdict(set)
uses: dict[str, tuple[list[str], list[str]]] = {}
for rel, info in files.items():
    own = folder_of(rel)
    other_folders, other_packages = set(), set()
    for target in info["imports"]:
        if target.startswith("dart:"):
            continue
        if target.startswith("package:"):
            name = target[len("package:") :].split("/")[0]
            if name == PUBSPEC.get("name"):
                continue
            packages[name].add(own)
            if name != "flutter":
                other_packages.add(name)
            continue
        resolved = os.path.normpath(os.path.join(os.path.dirname(rel), target))
        to = folder_of(resolved)
        if to != own:
            edges[(own, to)] += 1
            other_folders.add(to)
    uses[rel] = (sorted(other_folders), sorted(other_packages))


def page_name(folder: str) -> str:
    return "lib.md" if folder == "(lib)" else f"{folder}.md"


def title(folder: str) -> str:
    return "lib/ (main.dart)" if folder == "(lib)" else f"lib/{folder}/"


# Jede Seite muss im Menü stehen (nav in mkdocs.yml). Kommt ein Ordner unter
# lib/ dazu, sagt der Bau das hier, statt die Seite still auszulassen.
nav = (DOKU / "mkdocs.yml").read_text(encoding="utf-8")
missing = [f for f in folders if f"referenz/code/{page_name(f)}" not in nav]
if missing:
    lines = "\n".join(f"          - {title(f)}: referenz/code/{page_name(f)}" for f in missing)
    raise SystemExit(f"In doku/mkdocs.yml fehlt unter „Code nach Ordnern“:\n{lines}")

# Alte Seiten weg: Ein gelöschter Ordner soll nicht stehen bleiben.
shutil.rmtree(DOCS / "referenz" / "code", ignore_errors=True)

with open_out("referenz/code/index.md", "w") as out:
    total_files = len(files)
    total_lines = sum(info["lines"] for info in files.values())
    out.write("# Code nach Ordnern\n\n")
    out.write(f"!!! info \"Aus dem Code erzeugt\"\n    {STAND}\n\n")
    out.write(
        "Je Ordner unter `lib/` eine Seite mit seinen Dateien, deren Zeilenzahl und den öffentlichen "
        "Typen, Funktionen und Werten auf oberster Ebene. Die Beschreibung ist der erste Absatz des "
        "Doc-Kommentars im Code, unverändert bis auf die Kürzung. Private Namen (mit `_`) und die "
        "Mitglieder von Klassen stehen nicht hier: Dafür ist der Quelltext da, auf den jede Datei verlinkt.\n\n"
    )
    out.write(f"Zusammen: **{total_files} Dateien, {number(total_lines)} Zeilen** Dart unter `lib/`.\n\n")
    out.write("| Ordner | Dateien | Zeilen | Inhalt |\n| --- | ---: | ---: | --- |\n")
    for folder in folders:
        rels = by_folder[folder]
        count = sum(files[r]["lines"] for r in rels)
        note = "Einstieg der App: `main()`, App-Rahmen und die fünf Reiter." if folder == "(lib)" else FOLDER_NOTES.get(folder, "")
        out.write(f"| [`{title(folder)}`]({page_name(folder)}) | {len(rels)} | {number(count)} | {note} |\n")
    out.write("\n## Importe zwischen den Ordnern\n\n")
    out.write(
        "Gezählt sind `import`-Zeilen: Die Zeile nennt den Ordner, der importiert, die Spalte den, aus dem "
        "importiert wird. Ein Punkt heißt: kein Import. Einordnung: [Aufbau und Abhängigkeiten](../../architektur/aufbau.md).\n\n"
    )
    out.write("| importiert → | " + " | ".join(f"`{f}`" for f in folders) + " |\n")
    out.write("| --- | " + " | ".join("---:" for _ in folders) + " |\n")
    for a in folders:
        out.write(f"| **`{a}`** | " + " | ".join(str(edges[(a, b)]) if edges[(a, b)] else "·" for b in folders) + " |\n")

for folder in folders:
    with open_out(f"referenz/code/{page_name(folder)}", "w") as out:
        out.write(f"# {title(folder)}\n\n")
        out.write(f"!!! info \"Aus dem Code erzeugt\"\n    {STAND}\n\n")
        if folder in FOLDER_NOTES:
            out.write(FOLDER_NOTES[folder] + "\n\n")
        for rel in by_folder[folder]:
            info = files[rel]
            name = rel.split("/")[-1]
            out.write(f"## {name} {{ #{re.sub(r'[^a-z0-9]+', '-', name.lower()).strip('-')} }}\n\n")
            meta = [f"{number(info['lines'])} Zeilen", f"[Quelltext]({GITHUB}/lib/{rel})"]
            other_folders, other_packages = uses[rel]
            if other_folders:
                meta.append("nutzt " + ", ".join(f"`{f}`" for f in other_folders))
            if other_packages:
                meta.append("Pakete " + ", ".join(f"`{p}`" for p in other_packages))
            out.write(" · ".join(meta) + "\n\n")
            if info["head"]:
                out.write(info["head"] + "\n\n")
            if info["declarations"]:
                for kind, decl, text in info["declarations"]:
                    out.write(f"`{decl}` ({KINDS[kind]})\n")
                    out.write(f":   {text or '*ohne Doc-Kommentar*'}\n\n")
            else:
                out.write("*Keine öffentlichen Deklarationen auf oberster Ebene.*\n\n")

# --- Datenbankschema -----------------------------------------------------

db_source = (LIB / "data" / "app_db.dart").read_text(encoding="utf-8")
schema_match = re.search(r"_schema = '''\n(.*?)\n''';", db_source, re.S)
if not schema_match:
    raise SystemExit("Das Schema in lib/data/app_db.dart ließ sich nicht finden (static const String _schema).")


def split_columns(body: str) -> list[str]:
    """Zerlegt den Inhalt der Klammer eines CREATE TABLE an den Kommas der obersten Ebene."""
    items, depth, current = [], 0, ""
    for char in body:
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        if char == "," and depth == 0:
            items.append(current.strip())
            current = ""
        else:
            current += char
    if current.strip():
        items.append(current.strip())
    return items


tables: dict[str, dict] = {}
dropped: list[str] = []
for statement in re.split(r";\s*", " ".join(schema_match.group(1).split())):
    create = re.match(r"CREATE TABLE IF NOT EXISTS (\w+) \((.*)\)\s*(WITHOUT ROWID)?$", statement)
    index = re.match(r"CREATE (UNIQUE )?INDEX IF NOT EXISTS (\w+) ON (\w+) \((.*)\)$", statement)
    drop = re.match(r"DROP TABLE IF EXISTS (\w+)$", statement)
    if create:
        columns, constraints = [], []
        for item in split_columns(create.group(2)):
            if item.upper().startswith(("PRIMARY KEY", "UNIQUE", "FOREIGN KEY", "CHECK")):
                constraints.append(item)
            else:
                column, _, rest = item.partition(" ")
                columns.append((column, rest, ""))
        tables[create.group(1)] = {
            "columns": columns,
            "constraints": constraints,
            "indexes": [],
            "rowid": not create.group(3),
        }
    elif index:
        tables[index.group(3)]["indexes"].append((index.group(2), bool(index.group(1)), index.group(4)))
    elif drop:
        dropped.append(drop.group(1))

# Später hinzugekommene Spalten: die Liste der ALTER-Befehle mit ihrem Kommentar.
alter_block = re.search(r"for \(final column in const \[(.*?)\]\) \{", db_source, re.S)
comment: list[str] = []
last_was_alter = False
for line in (alter_block.group(1) if alter_block else "").split("\n"):
    line = line.strip()
    if line.startswith("//"):
        if last_was_alter:
            comment = []
        comment.append(line[2:].strip())
        last_was_alter = False
        continue
    alter = re.match(r"""['"]ALTER TABLE (\w+) ADD COLUMN (\w+) ?(.*?)['"],?$""", line)
    if alter and alter.group(1) in tables:
        tables[alter.group(1)]["columns"].append((alter.group(2), alter.group(3), escape(" ".join(comment))))
        last_was_alter = True

extra_indexes = re.findall(r"CREATE (UNIQUE )?INDEX IF NOT EXISTS (\w+) '\s*\n?\s*'ON (\w+) \(([^)]*)\)", db_source)
for unique, name, table, cols in extra_indexes:
    if table in tables and not any(i[0] == name for i in tables[table]["indexes"]):
        tables[table]["indexes"].append((name, bool(unique), cols))

with open_out("referenz/datenbankschema.md", "w") as out:
    out.write("# Datenbankschema\n\n")
    out.write(f"!!! info \"Aus dem Code erzeugt\"\n    {STAND}\n\n")
    out.write(
        "Alle Tabellen der SQLite-Datei `tcg_collector.sqlite`, gelesen aus `AppDb._schema` und der Liste der "
        f"später hinzugekommenen Spalten in [`lib/data/app_db.dart`]({GITHUB}/lib/data/app_db.dart). "
        "Wozu die Tabellen dienen und wie sie zusammenhängen, steht unter [Datenbank](../daten/datenbank.md).\n\n"
    )
    out.write(f"Zusammen: **{len(tables)} Tabellen**.\n\n")
    for name in sorted(tables):
        table = tables[name]
        out.write(f"## {name}\n\n")
        out.write("| Spalte | Typ und Zusätze | Später hinzugekommen |\n| --- | --- | --- |\n")
        for column, rest, note in table["columns"]:
            out.write(f"| `{column}` | {('`' + rest + '`') if rest else ''} | {note} |\n")
        out.write("\n")
        for constraint in table["constraints"]:
            out.write(f"- Schlüssel: `{constraint}`\n")
        for index_name, unique, cols in table["indexes"]:
            out.write(f"- Index `{index_name}`{' (eindeutig)' if unique else ''} auf `({cols})`\n")
        if not table["rowid"]:
            out.write("- `WITHOUT ROWID`\n")
        out.write("\n")
    if dropped:
        out.write("## Entfernte Tabellen\n\n")
        out.write("Beim Öffnen der Datenbank gelöscht, falls aus einer alten Fassung noch vorhanden: ")
        out.write(", ".join(f"`{name}`" for name in dropped) + ".\n")

# --- Pakete --------------------------------------------------------------


def constraint(value) -> str:
    if isinstance(value, dict):
        if "sdk" in value:
            return f"aus dem SDK ({value['sdk']})"
        if "path" in value:
            return f"Pfad `{value['path']}`"
        return ", ".join(f"{k}: {v}" for k, v in value.items())
    return f"`{value}`" if value else ""


with open_out("referenz/pakete.md", "w") as out:
    out.write("# Pakete\n\n")
    out.write(f"!!! info \"Aus dem Code erzeugt\"\n    {STAND}\n\n")
    out.write(
        f"Die Abhängigkeiten aus [`pubspec.yaml`]({GITHUB}/pubspec.yaml). Die letzte Spalte nennt die Ordner unter "
        "`lib/`, die das Paket importieren; leer heißt, dass kein Dart-Code der App es direkt importiert "
        "(es wirkt dann über ein anderes Paket, die Plattform oder die Tests).\n\n"
    )
    out.write(f"Dart-SDK: `{PUBSPEC.get('environment', {}).get('sdk', '?')}`\n\n")
    for heading, key in (
        ("Zur Laufzeit", "dependencies"),
        ("Für Entwicklung und Tests", "dev_dependencies"),
        ("Ersetzte Pakete", "dependency_overrides"),
    ):
        entries = PUBSPEC.get(key) or {}
        if not entries:
            continue
        out.write(f"## {heading}\n\n| Paket | Version | Importiert in |\n| --- | --- | --- |\n")
        for name, value in entries.items():
            where = ", ".join(f"`{f}`" for f in sorted(packages.get(name, [])))
            out.write(f"| `{name}` | {constraint(value)} | {where} |\n")
        out.write("\n")
