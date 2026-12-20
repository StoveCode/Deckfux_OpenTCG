# Diese Dokumentation

Die Dokumentation liegt im Ordner `doku/` des Repositorys und wird mit MkDocs zu einer statischen Website gebaut. Sie ist von der App unabhängig: Nichts unter `doku/` wird in die App eingebaut.

## Aufbau

```text
doku/
├── README.md               Kurzanleitung
├── mkdocs.yml              Einstellungen und Gliederung
├── requirements.txt        Python-Pakete mit festen Versionen
├── Dockerfile              Bau und Auslieferung in zwei Stufen
├── Dockerfile.dockerignore Was in den Bau hineindarf
├── docker-compose.yml      Start als Container
├── nginx.conf              Webserver im Container
├── scripts/                Erzeuger für die Referenzseiten
└── docs/                   Die Seiten
    ├── architektur/  daten/  scan/  funktionen/  entwicklung/
    └── referenz/     teils geschrieben, teils erzeugt
```

## Geschriebene und erzeugte Seiten

| Art | Seiten | Quelle |
| --- | --- | --- |
| Geschrieben | alles außer den folgenden | Markdown unter `doku/docs` |
| Erzeugt | [Code-Referenz](../referenz/code/index.md) | Doc-Kommentare (`///`) aller Dateien unter `lib/` |
| Erzeugt | [Datenbankschema](../referenz/datenbankschema.md) | `_schema` und die Ergänzungen in `lib/data/app_db.dart` |
| Erzeugt | [Pakete](../referenz/pakete.md) | `pubspec.yaml` und die Importe unter `lib/` |
| Geladen | Mermaid (Zeichnen der Diagramme) | npm-Registry, mit Prüfsumme |

Die erzeugten Seiten stehen nicht im Git (`doku/.gitignore`). Sie entstehen vor jedem Bau neu und können deshalb nicht veralten.

```mermaid
flowchart LR
    Lib["lib/**/*.dart"] --> Gen["scripts/erzeugen.py"]
    Pub["pubspec.yaml"] --> Gen
    Gen --> Ref["docs/referenz/code/*.md<br/>datenbankschema.md, pakete.md"]
    Gen --> Mer["docs/assets/javascripts/<br/>mermaid.min.js"]
    Hand["docs/**/*.md<br/>(geschrieben)"] --> MK["mkdocs build --strict"]
    Ref --> MK
    Mer --> MK
    Root["RELEASING.md<br/>(eingebunden)"] --> MK
    MK --> Site["site/<br/>statische Website"]
    Site --> Nginx["nginx im Container"]
```

## Mit Docker starten

Voraussetzung ist Docker mit Compose. Aus dem Wurzelordner des Repositorys:

```bash
docker compose -f doku/docker-compose.yml up -d --build
```

Die Dokumentation steht danach unter <http://localhost:8080>. Ein anderer Port:

```bash
DOKU_PORT=9000 docker compose -f doku/docker-compose.yml up -d --build
```

Anhalten:

```bash
docker compose -f doku/docker-compose.yml down
```

Der Bau läuft im Container in zwei Stufen. Die erste installiert die Python-Pakete, erzeugt die Referenzseiten und baut die Website. Die zweite enthält nur noch nginx und die fertigen Dateien. Der laufende Container braucht kein Python und keinen Zugriff auf das Repository.

Nach einer Änderung am Code oder an den Seiten denselben Befehl mit `--build` noch einmal ausführen.

Der Bau braucht das Netz: PyPI für die Python-Pakete, die npm-Registry für Mermaid und eine Registry für die beiden Basis-Images. Begrenzt Docker Hub die Zahl der Abrufe, lassen sich die Basis-Images über `--build-arg PYTHON_IMAGE=…` und `--build-arg NGINX_IMAGE=…` von einem Spiegel holen. Die Befehle dazu stehen in `doku/README.md`.

| Eigenschaft des Containers | Einstellung in `docker-compose.yml` |
| --- | --- |
| läuft ohne root-Rechte | Image `nginx-unprivileged`, Port 8080 |
| Dateisystem nur lesbar | `read_only: true`, `/tmp` als `tmpfs` |
| keine zusätzlichen Rechte | `cap_drop: ALL`, `no-new-privileges` |
| startet nach einem Neustart des Rechners wieder | `restart: unless-stopped` |
| meldet, ob er antwortet | `HEALTHCHECK` im Dockerfile |

`nginx.conf` setzt eine Content-Security-Policy, die dem Browser nur Inhalte vom eigenen Server erlaubt. Die Python-Pakete sind fest, die Basis-Images folgen ihren Tags (`python:3.13-slim`, `nginx-unprivileged:stable-alpine`) und bringen bei jedem neuen Bau die aktuellen Korrekturen mit.

### Vorschau beim Schreiben

Für die Arbeit an den Seiten gibt es einen zweiten Dienst, der bei jeder Änderung neu baut:

```bash
docker compose -f doku/docker-compose.yml --profile vorschau up vorschau
```

Die Vorschau steht unter <http://localhost:8000>. Sie bindet das Repository in den Container ein und ist nur für den eigenen Rechner gedacht.

## Ohne Docker

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r doku/requirements.txt
python doku/scripts/erzeugen.py
mkdocs serve -f doku/mkdocs.yml          # Vorschau
mkdocs build -f doku/mkdocs.yml --strict # Bau nach doku/site
```

## Werkzeuge und Erweiterungen

| Baustein | Version | Wozu |
| --- | --- | --- |
| MkDocs | 1.6.1 | Baut aus Markdown die Website |
| Material for MkDocs | 9.8.3 | Darstellung, Navigation, Suche |
| Plugin `search` | in MkDocs enthalten | Volltextsuche im Browser, Deutsch und Englisch, ohne Server |
| `pymdownx.superfences` | PyMdown Extensions | Mermaid-Diagramme aus Codeblöcken |
| `pymdownx.snippets` | PyMdown Extensions | Bindet Dateien aus dem Repository ein, etwa `RELEASING.md` |
| `pymdownx.tabbed`, `details`, `highlight` | PyMdown Extensions | Reiter, aufklappbare Hinweise, Quelltext mit Farben |
| `admonition`, `attr_list`, `def_list`, `footnotes`, `tables`, `toc` | Python-Markdown | Hinweiskästen, Anker, Tabellen, Inhaltsverzeichnis |

### Warum nur ein Plugin

Die Referenzseiten erzeugt ein eigenes kleines Skript vor dem Bau, kein MkDocs-Plugin. Das hat zwei Gründe:

- Die Seiten sind gewöhnliches Markdown und hängen an keinem Plugin, das gepflegt werden muss.
- Ein Wechsel des Werkzeugs bleibt einfach, siehe unten.

Die Website lädt im Betrieb nichts von fremden Servern: keine Schriften, keine Skripte, keine Statistik. Mermaid liegt als Datei bei, die Schrift ist die des Systems (`font: false` in `mkdocs.yml`). Die Dokumentation läuft deshalb auch in einem Netz ohne Internet.

### Stand der Werkzeuge

Stand Dezember 2026, bitte vor einer Aktualisierung neu prüfen:

- MkDocs 1.6.1 ist die aktuelle Version der Reihe 1.x. MkDocs 2.0 gibt es nur als Vorabversion, und sie kennt das bisherige Plugin-System nicht.
- Material for MkDocs ist im Wartungsmodus. Fehler und Sicherheitslücken werden laut Projekt noch bis zum 5. Mai 2027 behoben, neue Funktionen kommen nicht mehr. Das Theme verlangt MkDocs unter 2.
- Nachfolger der Material-Entwickler ist Zensical. Es liest `mkdocs.yml` und die hier genutzten Markdown-Erweiterungen, aber keine beliebigen MkDocs-Plugins.

Folge für dieses Projekt: Die Versionen in `requirements.txt` sind fest. Der Bau ist damit wiederholbar und bleibt es, auch wenn neue Versionen erscheinen. Ein Umstieg auf Zensical ist vorbereitet, weil außer `search` kein Plugin im Spiel ist. Die beiden Umgebungsvariablen `NO_MKDOCS_2_WARNING` und `DISABLE_MKDOCS_2_WARNING` im Dockerfile schalten nur den Hinweis auf MkDocs 2 ab, den das Theme beim Bau ausgibt.

## Regeln für die Seiten

- **Belege.** Eine Aussage über den Code nennt die Stelle: Klasse, Methode, Datei oder Test. Was nicht belegt ist, steht nicht da oder ist als Einschätzung gekennzeichnet.
- **Keine doppelten Zahlen.** Werte, die im Code als Konstante stehen, werden mit ihrem Namen genannt. Wo eine Zahl im Text steht, steht der Name der Konstante dabei.
- **Verweise auf Code** führen in die erzeugte Referenz: `../referenz/code/<ordner>.md#<datei-mit-bindestrichen>`.
- **Diagramme** sind Mermaid in Codeblöcken, keine Bilder.
- **Der Bau ist streng.** `mkdocs build --strict` bricht bei jedem toten Verweis und jedem fehlenden Anker ab. Ein umbenannter Abschnitt fällt so sofort auf.

## Eine Seite hinzufügen

1. Datei unter `doku/docs/<abschnitt>/` anlegen.
2. In `doku/mkdocs.yml` unter `nav` eintragen.
3. Bauen. Der strenge Bau meldet, was nicht stimmt.

## Was die Dokumentation nicht leistet

- Sie beschreibt den Stand des Codes zum Zeitpunkt des Baus. Die erzeugten Seiten ziehen von selbst nach, die geschriebenen nicht.
- Die erzeugte Code-Referenz nennt je Datei die öffentlichen Typen, Funktionen und Werte auf oberster Ebene mit dem ersten Absatz ihres Doc-Kommentars. Methoden innerhalb der Klassen stehen nicht darin. Sie ist kein vollständiges API-Dokument wie `dart doc`. Für Einzelheiten führt der Verweis „Quelltext“ an jeder Datei ins Repository.
- Die Bedienung der App steht in der README, nicht hier.
