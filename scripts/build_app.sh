#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="VoidCat"
BUNDLE_ID="com.wantlvmlab.voidcat"
VERSION="1.0.1"
BUILD_NUMBER="2"
MIN_MACOS="13.0"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

USE_SANDBOX=false
BUILD_DMG=false
BUILD_UNIVERSAL=false
for arg in "$@"; do
  case "$arg" in
    --sandbox) USE_SANDBOX=true ;;
    --dmg) BUILD_DMG=true ;;
    --universal) BUILD_UNIVERSAL=true ;;
  esac
done

echo "==> Building ${APP_NAME} (release)..."
if [[ "$BUILD_UNIVERSAL" == true ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
else
  swift build -c release
  BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
fi
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Creating app bundle at $APP_BUNDLE..."
rm -rf "$APP_BUNDLE" "$DIST_DIR/${APP_NAME}-macOS.zip"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/${APP_NAME}"
chmod +x "$MACOS_DIR/${APP_NAME}"

sed \
  -e "s/\$(EXECUTABLE_NAME)/${APP_NAME}/g" \
  -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/${BUNDLE_ID}/g" \
  -e "s/\$(MARKETING_VERSION)/${VERSION}/g" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/${BUILD_NUMBER}/g" \
  -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/${MIN_MACOS}/g" \
  "$ROOT_DIR/Packaging/Info.plist" > "$CONTENTS_DIR/Info.plist"

cp "$ROOT_DIR/Packaging/PrivacyInfo.xcprivacy" "$RESOURCES_DIR/PrivacyInfo.xcprivacy"

echo "==> Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

if [[ "$USE_SANDBOX" == true ]]; then
  echo "==> Ad-hoc code signing with App Sandbox entitlements..."
  codesign --force --deep --entitlements "$ROOT_DIR/Packaging/VoidCat.entitlements" --sign - "$APP_BUNDLE"
else
  echo "==> Ad-hoc code signing..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Archiving ${APP_NAME}-macOS.zip..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/${APP_NAME}-macOS.zip"

if [[ "$BUILD_DMG" == true ]]; then
  echo "==> Creating installable ${APP_NAME}.dmg..."
  bash "$ROOT_DIR/scripts/build_dmg.sh" "$APP_BUNDLE" "$DIST_DIR/${APP_NAME}.dmg"
fi

echo "==> Done! Artifacts in $DIST_DIR:"
ls -lh "$DIST_DIR"
