#!/bin/zsh
# Prüft einen Release-Bau, bevor er veröffentlicht wird: Liegen die
# Bibliotheken im Paket, ohne die die App nicht startet?
#
#   zsh tool/release_check.sh <Deckfux.apk oder app-release.aab> <Runner.app>
#
# Hintergrund (1.29.7): SQLite und objective_c kommen über Bau-Skripte der
# Pakete (native assets) ins Paket. Fehlt der Ordner build/, hält Flutter sie
# anhand von .dart_tool/flutter_build für fertig und packt sie nicht neu ein.
# Der Bau läuft durch, Signatur und Version stimmen, die App bleibt aber auf
# dem Startbild stehen. Wer build/ löscht, löscht darum auch
# .dart_tool/flutter_build (oder nimmt „flutter clean“).
fehler=0
apk=$1
app=$2
if [ -n "$apk" ]; then
  # Im App-Bundle für den Play Store liegen die Bibliotheken unter base/.
  case "$apk" in *.aab) vor=base/; art=AAB ;; *) vor=; art=APK ;; esac
  for so in lib/arm64-v8a/libsqlite3.so lib/arm64-v8a/libapp.so lib/arm64-v8a/libflutter.so; do
    if unzip -l "$apk" | grep -q " $vor$so\$"; then echo "$art: $so da"; else echo "$art: $so FEHLT"; fehler=1; fi
  done
fi
if [ -n "$app" ]; then
  for fw in sqlite3 objective_c App Flutter; do
    if [ -f "$app/Frameworks/$fw.framework/$fw" ]; then echo "iOS: $fw.framework da"; else echo "iOS: $fw.framework FEHLT"; fehler=1; fi
  done
fi
[ $fehler = 0 ] && echo "Release-Bau vollständig" || echo "Release-Bau UNVOLLSTÄNDIG"
exit $fehler
