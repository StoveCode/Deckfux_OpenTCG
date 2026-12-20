#!/usr/bin/env python3
"""Erzeugt, was die Dokumentation vor dem Bau braucht und nicht im Repository liegt.

    python3 doku/scripts/erzeugen.py

1. Die Referenzseiten aus dem Quelltext der App (referenz.py).
2. Mermaid für die Diagramme, lokal statt von einem fremden Server (mermaid.py).

Danach baut `mkdocs build` die Seite. Das Dockerfile ruft beides nacheinander
auf. Die Schritte sind bewusst ein eigenes Skript und kein MkDocs-Plugin: So
hängen sie an keiner Plugin-Schnittstelle und laufen mit jedem Werkzeug, das
Markdown aus docs/ liest.
"""

import runpy
from pathlib import Path

HERE = Path(__file__).resolve().parent

for step in ("referenz.py", "mermaid.py"):
    runpy.run_path(str(HERE / step), run_name="__main__")
    print(f"erzeugt: {step}")
