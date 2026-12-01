#!/bin/sh
# Baut App-Symbol und Startbild für iOS und Android aus den SVG-Quellen in
# diesem Ordner. Aufruf aus dem Projektordner: sh assets_src/build_icons.sh
# Braucht macOS (qlmanage, sips) und für das Bild in der App swift.
set -e
SRC="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SRC")"
TMP="$(mktemp -d)"

# SVG zu PNG ohne Transparenz, 1024 Pixel.
render() {
  qlmanage -t -s 1024 -o "$TMP" "$SRC/$1.svg" >/dev/null 2>&1
  sips -s format jpeg -s formatOptions 100 "$TMP/$1.svg.png" --out "$TMP/$1.jpg" >/dev/null
  sips -s format png "$TMP/$1.jpg" --out "$TMP/$1.png" >/dev/null
}
size() { sips -z "$2" "$2" "$TMP/$1.png" --out "$3" >/dev/null; }

render app_icon
render app_icon_android
render launch_image

IOS="$ROOT/ios/Runner/Assets.xcassets"
for entry in 20x20@1x:20 20x20@2x:40 20x20@3x:60 29x29@1x:29 29x29@2x:58 29x29@3x:87 \
  40x40@1x:40 40x40@2x:80 40x40@3x:120 60x60@2x:120 60x60@3x:180 76x76@1x:76 76x76@2x:152 \
  83.5x83.5@2x:167 1024x1024@1x:1024; do
  size app_icon "${entry##*:}" "$IOS/AppIcon.appiconset/Icon-App-${entry%%:*}.png"
done
size launch_image 120 "$IOS/LaunchImage.imageset/LaunchImage.png"
size launch_image 240 "$IOS/LaunchImage.imageset/LaunchImage@2x.png"
size launch_image 360 "$IOS/LaunchImage.imageset/LaunchImage@3x.png"

RES="$ROOT/android/app/src/main/res"
for entry in mdpi:48:108:96 hdpi:72:162:144 xhdpi:96:216:192 xxhdpi:144:324:288 xxxhdpi:192:432:384; do
  d="${entry%%:*}"; rest="${entry#*:}"
  icon="${rest%%:*}"; rest="${rest#*:}"
  size app_icon "$icon" "$RES/mipmap-$d/ic_launcher.png"
  size app_icon_android "${rest%%:*}" "$RES/mipmap-$d/ic_launcher_adaptive.png"
  size launch_image "${rest#*:}" "$RES/mipmap-$d/launch_image.png"
done
# Der Kopf allein mit durchsichtigem Grund, für leere Listen in der App.
# qlmanage legt immer einen weißen Grund darunter, darum hier ein eigenes
# kleines Programm (braucht die Xcode-Werkzeuge).
mkdir -p "$ROOT/assets"
swift "$SRC/svg2png.swift" "$SRC/fuchs_kopf.svg" "$ROOT/assets/fuchs.png" 384
cp "$TMP/app_icon.png" "$SRC/vorschau.png"
rm -rf "$TMP"
echo "Symbole und Startbild gebaut."
