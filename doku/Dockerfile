# Dokumentation von Deckfux: bauen und ausliefern.
#
# Der Bau-Kontext ist der Wurzelordner des Repositorys, nicht doku/: Die
# Referenzseiten entstehen aus lib/ und pubspec.yaml. Was in den Kontext
# darf, steht in doku/Dockerfile.dockerignore.
#
#   docker compose -f doku/docker-compose.yml up -d --build
#
# Stufe 1 braucht beim Bau das Netz (PyPI für die Python-Pakete, die
# npm-Registry für Mermaid). Der fertige Container braucht keins.

# Die Basis-Images lassen sich beim Bau ersetzen, etwa durch einen Spiegel,
# wenn Docker Hub die Zahl der Abrufe begrenzt:
#   --build-arg PYTHON_IMAGE=mirror.gcr.io/library/python:3.13-slim
#   --build-arg NGINX_IMAGE=mirror.gcr.io/nginxinc/nginx-unprivileged:stable-alpine
ARG PYTHON_IMAGE=python:3.13-slim
ARG NGINX_IMAGE=nginxinc/nginx-unprivileged:stable-alpine

# --- Stufe 1: Seiten erzeugen und bauen --------------------------------------
FROM ${PYTHON_IMAGE} AS bau

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_ROOT_USER_ACTION=ignore \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    NO_MKDOCS_2_WARNING=1 \
    DISABLE_MKDOCS_2_WARNING=true

WORKDIR /repo

# Erst die Pakete, dann Mermaid: Beide Schichten bleiben im Zwischenspeicher,
# solange sich requirements.txt und scripts/ nicht ändern.
COPY doku/requirements.txt doku/requirements.txt
RUN pip install -r doku/requirements.txt

COPY doku/scripts/ doku/scripts/
RUN python doku/scripts/mermaid.py

# Der Quelltext, aus dem die Referenz entsteht, und die Seiten selbst.
COPY pubspec.yaml RELEASING.md ./
COPY lib/ lib/
COPY doku/ doku/

# --strict: Ein toter Verweis oder ein fehlender Anker bricht den Bau ab.
RUN python doku/scripts/erzeugen.py \
    && mkdocs build --strict -f doku/mkdocs.yml -d /site

# --- Stufe 2: ausliefern -----------------------------------------------------
# nginx ohne root-Rechte, lauscht auf 8080.
FROM ${NGINX_IMAGE} AS web

COPY doku/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=bau /site /usr/share/nginx/html

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1
