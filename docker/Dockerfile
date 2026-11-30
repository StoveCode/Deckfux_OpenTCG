# Liefert die Web-Fassung der App aus. Vorher im Projektordner bauen:
#   flutter build web --release
#   docker build -f docker/Dockerfile -t tcg-collector-web .
#   docker run -d -p 8080:80 --name tcg-collector tcg-collector-web
FROM nginx:1.27-alpine
COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY build/web /usr/share/nginx/html
