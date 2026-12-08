#!/usr/bin/env bash
set -euo pipefail

# Build, Developer-ID sign, optionally notarize, and package DeskGate.app into dist/DeskGate-<version>.dmg + .zip
#
# Usage:
#   ./scripts/release.sh
#   VERSION=1.0.0 SIGNING_IDENTITY="Developer ID Application: Frozen Pizza Creative LLC (557A6YV7JG)" NOTARY_PROFILE="notarytool-profile" ./scripts/release.sh

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-Developer ID Application: Frozen Pizza Creative LLC (557A6YV7JG)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
DIST_DIR="$REPO_DIR/dist"
APP_BUNDLE="$DIST_DIR/DeskGate.app"
ZIP_PATH="$DIST_DIR/DeskGate-${VERSION}-macos.zip"
DMG_PATH="$DIST_DIR/DeskGate-${VERSION}-macos.dmg"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

echo "==> Building signed DeskGate.app (v${VERSION})..."
APP_DIR="$APP_BUNDLE" \
SIGNING_IDENTITY="$SIGNING_IDENTITY" \
VERSION="$VERSION" \
SKIP_CLI_LINK=1 \
  "$REPO_DIR/scripts/build-app.sh"

echo "==> Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Creating ZIP archive: $ZIP_PATH"
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [ -n "$NOTARY_PROFILE" ]; then
  echo "==> Submitting to Apple notarization service (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket..."
  xcrun stapler staple "$APP_BUNDLE"
  rm -f "$ZIP_PATH"
  ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
else
  echo "==> Skipping notarization (set NOTARY_PROFILE=<keychain-profile> to notarize and staple)."
fi

echo "==> Creating DMG installer: $DMG_PATH"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
cp -R "$APP_BUNDLE" "$STAGE_DIR/DeskGate.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "DeskGate ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov -format UDZO \
  "$DMG_PATH" >/dev/null

if [ "$SIGNING_IDENTITY" != "-" ]; then
  codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG_PATH"
fi

if [ -n "$NOTARY_PROFILE" ]; then
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

echo ""
echo "Release artifacts ready:"
ls -lh "$ZIP_PATH" "$DMG_PATH"
