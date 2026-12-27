#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <path/to/VoidCat.app> <output/VoidCat.dmg>" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$1"
OUTPUT_DMG="$2"
VOL_NAME="VoidCat"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: app bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/voidcat-dmg.XXXXXX")"
STAGING_DIR="$WORK_DIR/staging"
RW_DMG="$WORK_DIR/${VOL_NAME}-rw.dmg"
MOUNT_POINT=""
ATTACH_DEV=""
BG_DIR="$STAGING_DIR/.background"
BG_PNG="$BG_DIR/background.png"

cleanup() {
  if [[ -n "$ATTACH_DEV" ]]; then
    hdiutil detach "$ATTACH_DEV" -force >/dev/null 2>&1 || true
  elif [[ -n "$MOUNT_POINT" ]]; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGING_DIR" "$BG_DIR"

echo "==> Preparing DMG staging directory..."
ditto "$APP_BUNDLE" "$STAGING_DIR/VoidCat.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Rendering DMG installer background..."
swift "$ROOT_DIR/scripts/generate_dmg_bg.swift" "$BG_PNG"

echo "==> Creating temporary read-write DMG..."
hdiutil create \
  -volname "$VOL_NAME" \
  -size 24m \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -fs HFS+ \
  -format UDRW \
  "$RW_DMG" >/dev/null

echo "==> Mounting temporary DMG to apply Finder layout..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
ATTACH_DEV="$(echo "$ATTACH_OUT" | awk '/^\/dev\/disk/ {print $1; exit}')"
MOUNT_POINT="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"
MOUNT_VOL_NAME="$(basename "$MOUNT_POINT")"

# Configure polished drag-to-Applications Finder layout (gracefully skipped in headless CI)
osascript <<EOF || true
tell application "Finder"
    tell disk "$MOUNT_VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 820, 520}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 112
        set text size of opts to 13
        set background picture of opts to file ".background:background.png"
        set position of item "VoidCat.app" of container window to {175, 190}
        set position of item "Applications" of container window to {445, 190}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF

# Copy .VolumeIcon.icns and apply custom volume icon bits AFTER Finder finishes writing .DS_Store
# so Finder's update pass never removes .VolumeIcon.icns or clears the custom-icon flag
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$MOUNT_POINT/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$MOUNT_POINT" || true
    SetFile -a V "$MOUNT_POINT/.VolumeIcon.icns" || true
  fi
fi

sync
sleep 0.5
hdiutil detach "$ATTACH_DEV" >/dev/null
ATTACH_DEV=""
MOUNT_POINT=""

echo "==> Compressing final read-only DMG to $OUTPUT_DMG..."
mkdir -p "$(dirname "$OUTPUT_DMG")"
rm -f "$OUTPUT_DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUTPUT_DMG" >/dev/null
hdiutil verify "$OUTPUT_DMG" >/dev/null

# Also stamp the custom VoidCat icon onto the .dmg file itself so Finder shows it immediately
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  swift -e '
import AppKit
let args = CommandLine.arguments
guard args.count >= 3, let icon = NSImage(contentsOfFile: args[1]) else { exit(1) }
guard NSWorkspace.shared.setIcon(icon, forFile: args[2], options: []) else { exit(2) }
' "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$OUTPUT_DMG"
fi

echo "==> Verified installable DMG: $OUTPUT_DMG ($(du -h "$OUTPUT_DMG" | awk '{print $1}'))"
