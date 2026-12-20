# Technische Dokumentation von Deckfux

Architektur, Daten, Scan-Logik, Funktionen und Entwicklung der App, gebaut mit [MkDocs](https://www.mkdocs.org/) und [Material for MkDocs](https://squidfunk.github.io/mkdocs-material/). Dieser Ordner ist von der App unabhängig: Nichts hier wird in die App eingebaut.

## Starten

Voraussetzung ist Docker mit Compose. Aus dem Wurzelordner des Repositorys:

```bash
docker compose -f doku/docker-compose.yml up -d --build
```

Die Dokumentation steht danach unter <http://localhost:8080>.

| Aufgabe | Befehl |
| --- | --- |
| Anderer Port | `DOKU_PORT=9000 docker compose -f doku/docker-compose.yml up -d --build` |
| Nach Änderungen neu bauen | derselbe Befehl mit `--build` |
| Anhalten | `docker compose -f doku/docker-compose.yml down` |
| Vorschau beim Schreiben | `docker compose -f doku/docker-compose.yml --profile vorschau up vorschau`, dann <http://localhost:8000> |

Der Bau braucht das Netz (PyPI für die Python-Pakete, die npm-Registry für Mermaid). Der laufende Container braucht keins, und die Seiten laden nichts von fremden Servern.

Begrenzt Docker Hub die Zahl der Abrufe, lassen sich die beiden Basis-Images über einen Spiegel holen:

```bash
docker compose -f doku/docker-compose.yml build \
  --build-arg PYTHON_IMAGE=mirror.gcr.io/library/python:3.13-slim \
  --build-arg NGINX_IMAGE=mirror.gcr.io/nginxinc/nginx-unprivileged:stable-alpine
docker compose -f doku/docker-compose.yml up -d
```

## Ohne Docker

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r doku/requirements.txt
python doku/scripts/erzeugen.py            # Referenzseiten und Mermaid
mkdocs serve -f doku/mkdocs.yml            # Vorschau unter http://127.0.0.1:8000
mkdocs build -f doku/mkdocs.yml --strict   # Bau nach doku/site
```

## Aufbau

| Pfad | Inhalt |
| --- | --- |
| `mkdocs.yml` | Einstellungen und Gliederung |
| `docs/` | Die Seiten. `docs/referenz/code/`, `datenbankschema.md` und `pakete.md` entstehen beim Bau aus dem Quelltext und stehen nicht im Git. |
| `scripts/` | `erzeugen.py` ruft `referenz.py` (Seiten aus `lib/` und `pubspec.yaml`) und `mermaid.py` (Mermaid mit Prüfsumme aus der npm-Registry). |
| `requirements.txt` | Python-Pakete mit festen Versionen |
| `Dockerfile`, `Dockerfile.dockerignore`, `nginx.conf`, `docker-compose.yml` | Bau in zwei Stufen und Auslieferung mit nginx ohne root-Rechte |

Der Bau ist streng (`mkdocs build --strict`): Ein toter Verweis oder ein fehlender Anker bricht ihn ab.

Mehr dazu, auch zum Stand von MkDocs und zum Weg zu Zensical, steht in der Dokumentation selbst unter „Entwicklung“, „Diese Dokumentation“ (`docs/entwicklung/doku.md`).
