"""Legt Mermaid in die gebaute Seite, damit die Diagramme ohne fremden Server laufen.

Das Theme (Material for MkDocs) lädt Mermaid sonst beim Öffnen einer Seite von
unpkg.com. Findet es die Bibliothek schon vor (extra_javascript in mkdocs.yml),
lädt es nichts nach. Die Datei liegt nicht im Repository (rund 3 MB): Sie kommt
beim ersten Bau aus dem npm-Paket, mit festgelegter Version und Prüfsumme, und
bleibt danach im Zwischenspeicher.

Aufruf über erzeugen.py oder für sich: python3 doku/scripts/mermaid.py
"""

import base64
import hashlib
import io
import os
import tarfile
import urllib.request
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ausgabe import open_out  # noqa: E402

# Dieselbe Hauptversion, die das Theme selbst laden würde (mermaid@11).
VERSION = "11.17.2"
# Prüfsumme des Pakets laut npm (`npm view mermaid@<Version> dist.integrity`).
INTEGRITY = "sha512-V6K3C8EBdEsPFZXSKMJe6ppQOENxuHARr9GvHX4hh47lAbhMRD9qf4oEK7LoaRQxULMa80/qt5gHO73aCleBBg=="
URL = f"https://registry.npmjs.org/mermaid/-/mermaid-{VERSION}.tgz"
MEMBER = "package/dist/mermaid.min.js"

CACHE = Path(os.environ.get("DOKU_CACHE") or Path(__file__).resolve().parent.parent / ".cache")


def fetch() -> bytes:
    """Lädt das Paket, prüft es und gibt mermaid.min.js zurück."""
    with urllib.request.urlopen(URL, timeout=120) as response:
        package = response.read()
    algorithm, _, expected = INTEGRITY.partition("-")
    actual = base64.b64encode(hashlib.new(algorithm, package).digest()).decode()
    if actual != expected:
        raise SystemExit(f"Mermaid {VERSION}: Die Prüfsumme des Pakets stimmt nicht, nichts übernommen.")
    with tarfile.open(fileobj=io.BytesIO(package), mode="r:gz") as tar:
        member = tar.extractfile(MEMBER)
        if member is None:
            raise SystemExit(f"Mermaid {VERSION}: {MEMBER} fehlt im Paket.")
        return member.read()


def script() -> bytes:
    cached = CACHE / f"mermaid-{VERSION}.min.js"
    if cached.exists():
        return cached.read_bytes()
    try:
        data = fetch()
    except OSError as error:
        raise SystemExit(
            f"Mermaid {VERSION} ließ sich nicht laden ({error}). Der erste Bau braucht Netz zu registry.npmjs.org."
        ) from error
    CACHE.mkdir(parents=True, exist_ok=True)
    cached.write_bytes(data)
    return data


with open_out("assets/javascripts/mermaid.min.js", "wb") as out:
    out.write(script())
