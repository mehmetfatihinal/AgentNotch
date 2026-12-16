#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-1.0.0}"
APP_BUNDLE="$ROOT_DIR/build/AgentNotch.app"
DMG_PATH="$ROOT_DIR/build/AgentNotch-v${VERSION}.dmg"
STAGE_DIR="$ROOT_DIR/build/dmg-stage"

echo "==> Running release build..."
"$ROOT_DIR/scripts/build-app.sh"

echo "==> Staging DMG contents..."
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"
ditto "$APP_BUNDLE" "$STAGE_DIR/AgentNotch.app"
ln -s /Applications "$STAGE_DIR/Applications"

echo "==> Creating compressed DMG: $DMG_PATH"
hdiutil create \
    -volname "AgentNotch" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

rm -rf "$STAGE_DIR"

SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
SIZE="$(du -sh "$DMG_PATH" | awk '{print $1}')"
echo "Created DMG: $DMG_PATH ($SIZE)"
echo "SHA256: $SHA256"
