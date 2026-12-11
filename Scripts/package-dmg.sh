#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/PausePilot.app"
WORK="$(mktemp -d "${TMPDIR:-/private/tmp}/pausepilot.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/iconset.iconset"
BUILD_CACHE="$WORK/cache"
BUILD_CONFIG="$WORK/config"

mkdir -p "$DIST" "$BUILD_CACHE" "$BUILD_CONFIG" "$ICONSET"
if [[ -d "$APP" ]]; then
    rm -rf "$APP"
fi

CLANG_MODULE_CACHE_PATH="$BUILD_CACHE" \
SWIFT_MODULECACHE_PATH="$BUILD_CACHE" \
swift build -c release --disable-sandbox --cache-path "$BUILD_CACHE" --config-path "$BUILD_CONFIG"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/out/Products/Release/PausePilot" "$APP/Contents/MacOS/PausePilot"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Assets/PausePilotIcon.svg" "$APP/Contents/Resources/PausePilotIcon.svg"

SOURCE="$ROOT/Assets/PausePilotIcon.svg"
sips -s format png -z 16 16 "$SOURCE" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -s format png -z 32 32 "$SOURCE" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -s format png -z 32 32 "$SOURCE" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -s format png -z 64 64 "$SOURCE" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -s format png -z 128 128 "$SOURCE" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -s format png -z 256 256 "$SOURCE" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -s format png -z 256 256 "$SOURCE" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -s format png -z 512 512 "$SOURCE" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -s format png -z 512 512 "$SOURCE" --out "$ICONSET/icon_512x512.png" >/dev/null
sips -s format png -z 1024 1024 "$SOURCE" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/PausePilotIcon.icns"

codesign --force --deep --sign - "$APP" >/dev/null
codesign --verify --deep --strict "$APP"

hdiutil create -volname "PausePilot" -srcfolder "$APP" -ov -format UDZO "$DIST/PausePilot.dmg" >/dev/null
hdiutil imageinfo "$DIST/PausePilot.dmg" | grep -E "image-type|partition-scheme|total-bytes|checksummed" || true

echo "Created: $APP"
echo "Created: $DIST/PausePilot.dmg"
