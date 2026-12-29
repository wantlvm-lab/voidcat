#!/usr/bin/env bash
set -euo pipefail

# Standalone media/snapshot tool runner.
# Compiles VoidCat's pure app sources (excluding Sources/VoidCat/main.swift) together with
# Tools/VoidCatMedia/*.swift into a temporary binary so ZERO snapshot/GIF/promo code ever
# lives inside Sources/VoidCat/, Package.swift, VoidCat.xcodeproj, or VoidCat.app.

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT_DIR"

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <snapshots|gifs|promo> <output-dir> [extra args...]" >&2
  exit 2
fi

MODE="$1"
OUT_DIR="$2"
shift 2

case "$MODE" in
  snapshots) FLAG="--render-snapshots" ;;
  gifs)      FLAG="--render-gifs" ;;
  promo)     FLAG="--render-promo" ;;
  *)
    echo "Unknown mode: $MODE (expected snapshots, gifs, or promo)" >&2
    exit 2
    ;;
esac

TOOL_BIN="${TMPDIR:-/tmp}/voidcat-media-tool"
ARCH="$(uname -m)"
CORE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/voidcat-core.XXXXXX")"
trap 'rm -rf "$CORE_DIR"' EXIT

CORE_SOURCES=()
while IFS= read -r file; do
  CORE_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Sources/VoidCatCore" -maxdepth 1 -name '*.swift' | sort)

echo "==> Compiling VoidCatCore module (${ARCH})..."
swiftc -O -target "${ARCH}-apple-macosx13.0" \
  -emit-module -emit-library -static \
  -module-name VoidCatCore \
  -parse-as-library \
  "${CORE_SOURCES[@]}" \
  -emit-module-path "$CORE_DIR/VoidCatCore.swiftmodule" \
  -o "$CORE_DIR/libVoidCatCore.a"

APP_SOURCES=()
while IFS= read -r file; do
  if [[ "$(basename "$file")" != "main.swift" ]]; then
    APP_SOURCES+=("$file")
  fi
done < <(find "$ROOT_DIR/Sources/VoidCat" -maxdepth 1 -name '*.swift' | sort)

MEDIA_SOURCES=()
while IFS= read -r file; do
  MEDIA_SOURCES+=("$file")
done < <(find "$ROOT_DIR/Tools/VoidCatMedia" -maxdepth 1 -name '*.swift' | sort)

echo "==> Compiling standalone media tool (${TOOL_BIN}, ${ARCH})..."
swiftc -O -target "${ARCH}-apple-macosx13.0" \
  -I "$CORE_DIR" \
  "${APP_SOURCES[@]}" \
  "${MEDIA_SOURCES[@]}" \
  "$CORE_DIR/libVoidCatCore.a" \
  -o "$TOOL_BIN"

rm -rf "$CORE_DIR"
trap - EXIT
exec "$TOOL_BIN" "$FLAG" "$OUT_DIR" "$@"
