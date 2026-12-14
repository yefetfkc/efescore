#!/bin/bash
# efeScore.app derleme betiği (Apple Silicon).
# Kullanım:  bash derle.sh [--kur]     (--kur: derleyince /Applications/efeScore.app'e de kurar)
# Çıktı:     ../efeScore.app
# Hata ayıklama derlemesi (köprü/pencere denemesi; yalnız geçici): EFESCORE_DEBUG=1 bash derle.sh
#            -> $WORK/efeScore-debug.app (sürüm paketine ve /Applications'a dokunmaz, --kur yok sayılır)
# Sunucu adresi Info.plist'teki EFEServerURL anahtarındadır (tek yer).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${EFESCORE_BUILD_DIR:-${TMPDIR:-/tmp}/efescore-derleme}"
VERSION="1.5.2"
DEBUGFLAG=""
APP="$HERE/../efeScore.app"
if [ "${EFESCORE_DEBUG:-0}" = "1" ]; then DEBUGFLAG="-D EFE_DEBUG"; APP="$WORK/efeScore-debug.app"; fi
BUILD="$(date +%Y%m%d%H%M)"

[ "$(uname -m)" = "arm64" ] || { echo "Bu betik Apple Silicon (arm64) için yazıldı." >&2; exit 1; }
mkdir -p "$WORK"

echo "→ 1/3 Swift uygulaması derleniyor…"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 $DEBUGFLAG \
  -o "$WORK/efeScore" "$HERE"/Sources/*.swift \
  -framework AppKit -framework WebKit -framework UserNotifications -framework Carbon -framework SwiftUI -framework Combine -framework ServiceManagement

echo "→ 2/3 İkonlar hazırlanıyor…"
swiftc -O -o "$WORK/ikon" "$HERE/araclar/ikon.swift"
ICONSET="$WORK/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$WORK/ikon" "$HERE/ikonlar/efescore.svg" "$WORK/icon1024.png" 1024
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/icon1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$WORK/icon1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$WORK/AppIcon.icns"
"$WORK/ikon" "$HERE/ikonlar/menubar.svg" "$WORK/MenuBarIcon.png" 18 menubar
"$WORK/ikon" "$HERE/ikonlar/menubar.svg" "$WORK/MenuBarIcon@2x.png" 36 menubar

echo "→ 3/3 Uygulama paketi oluşturuluyor ve imzalanıyor…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$WORK/efeScore" "$APP/Contents/MacOS/efeScore"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" "$HERE/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$WORK/AppIcon.icns" "$WORK/MenuBarIcon.png" "$WORK/MenuBarIcon@2x.png" "$APP/Contents/Resources/"
xattr -cr "$APP"
codesign --force --deep --sign - -r='designated => identifier "com.efe.efescore"' "$APP"
codesign --verify --deep --strict "$APP"
echo "✓ Hazır: $APP ($(du -sh "$APP" | cut -f1))"

if [ "${1:-}" = "--kur" ] && [ -z "$DEBUGFLAG" ]; then
  osascript -e 'tell application id "com.efe.efescore" to quit' >/dev/null 2>&1 || true
  sleep 1
  rsync -a --delete "$APP/" /Applications/efeScore.app/
  echo "✓ Kuruldu: /Applications/efeScore.app"
fi
