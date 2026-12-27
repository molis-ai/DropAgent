#!/usr/bin/env zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

BUILD_CONFIGURATION="${MOLIS_DROP_CONFIGURATION:-debug}"
case "$BUILD_CONFIGURATION" in
  debug|release) ;;
  *) echo "MOLIS_DROP_CONFIGURATION must be debug or release" >&2; exit 1 ;;
esac
if [[ "${MOLIS_DROP_VARIANT:-}" == local ]]; then
  swift build --jobs 1 --configuration "$BUILD_CONFIGURATION" --product molis-drop
else
  swift build --configuration "$BUILD_CONFIGURATION" --product molis-drop
fi
BIN_DIR="$(swift build --configuration "$BUILD_CONFIGURATION" --show-bin-path)"
bash "$ROOT/scripts/build-prologue.sh"

APP="$ROOT/dist/molis-drop.app"
BUNDLE_ID="local.dropagent"
if [[ "${MOLIS_DROP_VARIANT:-}" == "review" ]]; then
  APP="$ROOT/dist/molis-drop Review.app"
  BUNDLE_ID="local.dropagent.review"
elif [[ "${MOLIS_DROP_VARIANT:-}" == "local" ]]; then
  APP="$ROOT/dist/molis-drop Local.app"
  BUNDLE_ID="local.dropagent.daily"
fi
BIN="$BIN_DIR/molis-drop"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"
if [[ "$BUNDLE_ID" != "local.dropagent" ]]; then
  DISPLAY_NAME="$(basename "$APP" .app)"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName $DISPLAY_NAME" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $DISPLAY_NAME" "$APP/Contents/Info.plist"
fi
cp "$BIN" "$APP/Contents/MacOS/molis-drop"
chmod +x "$APP/Contents/MacOS/molis-drop"

ICON_SRC="$ROOT/scripts/make-icon.swift"
ICON_PNG="$ROOT/dist/molis-drop-1024.png"
ICONSET="$ROOT/dist/molis-drop.iconset"
ICNS="$APP/Contents/Resources/molis-drop.icns"
mkdir -p "$APP/Contents/Resources" "$ICONSET"
cp "$ROOT/../LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/../NOTICE" "$APP/Contents/Resources/NOTICE"
cp "$ROOT/.build/prologue/prologue.js" "$APP/Contents/Resources/prologue.js"
ditto "$BIN_DIR/SwiftTerm_SwiftTerm.bundle" "$APP/Contents/Resources/SwiftTerm_SwiftTerm.bundle"
swift "$ICON_SRC" "$ICON_PNG"
sips -z 16 16     "$ICON_PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$ICON_PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64     "$ICON_PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$ICON_PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$ICON_PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$ICON_PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
sips -z 1024 1024 "$ICON_PNG" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
iconutil -c icns "$ICONSET" -o "$ICNS"
rm -rf "$ICONSET" "$ICON_PNG"

ENT="$ROOT/App/molis-drop.entitlements"
IDENTITY=""
if [[ "$BUNDLE_ID" == "local.dropagent" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -n 1)"
fi

if [[ -n "${IDENTITY:-}" ]]; then
  codesign --force --sign "$IDENTITY" --options runtime --timestamp \
    --entitlements "$ENT" --identifier "$BUNDLE_ID" "$APP"
  echo "signed Developer ID: $IDENTITY"
else
  codesign --force --sign - --entitlements "$ENT" --identifier "$BUNDLE_ID" "$APP"
  echo "signed adhoc $BUNDLE_ID"
fi

echo "$APP"
