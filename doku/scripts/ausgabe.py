"""Wohin die erzeugten Dateien kommen: in den Ordner docs/ der Dokumentation.

Was hier entsteht, steht in doku/.gitignore und gehört nicht ins Repository.
"""

from pathlib import Path

DOKU = Path(__file__).resolve().parent.parent
DOCS = DOKU / "docs"


def open_out(relative: str, mode: str = "w"):
    """Öffnet eine Datei unter docs/ zum Schreiben und legt ihren Ordner an."""
    path = DOCS / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    return open(path, mode) if "b" in mode else open(path, mode, encoding="utf-8")
