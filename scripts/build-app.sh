#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="DeskGate"
APP_DIR="${APP_DIR:-/Applications/${APP_NAME}.app}"
CLI_LINK="${HOME}/.local/bin/desk-gate"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
BUNDLE_ID="${BUNDLE_ID:-pizza.frozen.DeskGate}"
VERSION="${VERSION:-1.0.0}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "1/4 Building release binary..."
cd "$REPO_DIR"
swift build -c release

echo "2/4 Generating macOS AppIcon.icns..."
ICON_PNG="$TMP_DIR/icon_1024.png"
ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
swift "$REPO_DIR/scripts/generate-icon.swift" "$ICON_PNG"

for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z "$sz2" "$sz2" "$ICON_PNG" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$TMP_DIR/AppIcon.icns"

echo "3/4 Packaging ${APP_DIR}..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp -f "$REPO_DIR/.build/release/desk-gate" "$APP_DIR/Contents/MacOS/desk-gate"
chmod +x "$APP_DIR/Contents/MacOS/desk-gate"
# Stamp the active macOS SDK version into LC_BUILD_VERSION (keeping minos 14.0)
# so macOS 26+ enables native Liquid Glass window chrome instead of legacy compatibility mode.
SDK_VER="$(xcrun --show-sdk-version 2>/dev/null || true)"
if [ -n "$SDK_VER" ] && command -v vtool >/dev/null 2>&1; then
  vtool -set-build-version macos 14.0 "$SDK_VER" -replace \
    -output "$APP_DIR/Contents/MacOS/desk-gate" \
    "$APP_DIR/Contents/MacOS/desk-gate"
fi
cp -f "$TMP_DIR/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>DeskGate</string>
    <key>CFBundleExecutable</key>
    <string>desk-gate</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DeskGate</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

if [ "$SIGNING_IDENTITY" = "-" ]; then
  codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP_DIR"
fi

if [ "${SKIP_CLI_LINK:-0}" != "1" ]; then
  echo "4/4 Linking CLI -> ${CLI_LINK}..."
  mkdir -p "$(dirname "$CLI_LINK")"
  ln -sf "$APP_DIR/Contents/MacOS/desk-gate" "$CLI_LINK"
fi

echo "Installed ${APP_DIR} and linked ${CLI_LINK}"
