#!/usr/bin/env bash
set -euo pipefail

# Build, Developer-ID sign, notarize, verify, and package DeskGate.app into dist/DeskGate-<version>-macos.dmg + .zip
#
# Usage:
#   SIGNING_IDENTITY="Developer ID Application: Your Team (TEAMID)" \
#   NOTARY_PROFILE="your-notarytool-profile" \
#   VERSION=1.0.0 \
#     ./scripts/release.sh
#
# For local unsigned/unnotarized test packaging, explicitly pass ALLOW_UNNOTARIZED=1.

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
ALLOW_UNNOTARIZED="${ALLOW_UNNOTARIZED:-0}"
DIST_DIR="$REPO_DIR/dist"
APP_BUNDLE="$DIST_DIR/DeskGate.app"
ZIP_PATH="$DIST_DIR/DeskGate-${VERSION}-macos.zip"
DMG_PATH="$DIST_DIR/DeskGate-${VERSION}-macos.dmg"

if [ -z "$SIGNING_IDENTITY" ]; then
  DETECTED_IDS="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ {print $2}' || true)"
  ID_COUNT="$(printf '%s\n' "$DETECTED_IDS" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [ "$ID_COUNT" -eq 1 ]; then
    SIGNING_IDENTITY="$DETECTED_IDS"
    echo "==> Using detected signing identity: $SIGNING_IDENTITY"
  else
    echo "Error: Set SIGNING_IDENTITY=\"Developer ID Application: Your Name (TEAMID)\"" >&2
    exit 1
  fi
fi

if [ -z "$NOTARY_PROFILE" ] && [ "$ALLOW_UNNOTARIZED" != "1" ]; then
  echo "Error: NOTARY_PROFILE is required for public release artifacts (or pass ALLOW_UNNOTARIZED=1 for local testing)." >&2
  exit 1
fi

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
  echo "==> Submitting app archive to Apple notarization service (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket to DeskGate.app..."
  xcrun stapler staple "$APP_BUNDLE"
  xcrun stapler validate "$APP_BUNDLE"
  rm -f "$ZIP_PATH"
  ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
else
  echo "==> Skipping notarization (ALLOW_UNNOTARIZED=1)."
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
  echo "==> Submitting DMG to Apple notarization service..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket to DMG..."
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"

  echo "==> Assessing Gatekeeper status..."
  spctl -a -vvv -t install "$APP_BUNDLE"
  spctl -a -vvv -t open --context context:primary-signature "$DMG_PATH"
fi

echo ""
echo "Release artifacts ready:"
ls -lh "$ZIP_PATH" "$DMG_PATH"
